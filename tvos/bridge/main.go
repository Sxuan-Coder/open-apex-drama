// Compiled into the Apple TV application as a static library.
package main

import "C"
import (
	"context"
	"encoding/json"
	"errors"
	"sync"
	"time"

	"github.com/beilunyang/openhongguo/adapters"
	"github.com/beilunyang/openhongguo/sdk"
	"github.com/beilunyang/openhongguo/sdk/model"
)

var initMu sync.Mutex
var client *sdk.Client

func sharedClient(file string) (*sdk.Client, error) {
	initMu.Lock()
	defer initMu.Unlock()
	if client == nil {
		c, err := adapters.NewClient(file, sdk.Options{RetryAttempts: 2})
		if err != nil {
			return nil, err
		}
		client = c
	}
	return client, nil
}

type page struct {
	Items any    `json:"items"`
	Next  string `json:"next"`
}

func next(more bool, cursor string) string {
	if more {
		return cursor
	}
	return ""
}

func request(file, operation, id, cursor string) (any, error) {
	c, err := sharedClient(file)
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	switch operation {
	case "discover":
		p, err := c.Discover(ctx, sdk.DiscoverOptions{Cursor: cursor})
		if err != nil {
			return nil, err
		}
		return page{p.Items, next(p.HasMore, p.Cursor)}, nil
	case "search":
		p, err := c.Search(ctx, id, sdk.SearchOptions{Cursor: cursor})
		if err != nil {
			return nil, err
		}
		return page{p.Items, next(p.HasMore, p.Cursor)}, nil
	case "episodes":
		p, err := c.ListEpisodes(ctx, id, sdk.EpisodeOptions{Cursor: cursor, PageSize: 100})
		if err != nil {
			return nil, err
		}
		return page{p.Items, next(p.HasMore, p.Cursor)}, nil
	case "play":
		p, err := c.ResolvePlayback(ctx, id, sdk.PlaybackOptions{})
		if errors.Is(err, sdk.ErrDRMProtected) && p != nil {
			key, keyErr := sdk.ContentKey(p)
			// Preserve clear alternatives when the SDK cannot supply a content key.
			return struct {
				*model.Playback
				ContentKey     string `json:"content_key,omitempty"`
				KeyUnavailable bool   `json:"key_unavailable,omitempty"`
			}{p, key.Hex, keyErr != nil}, nil
		}
		return p, err
	default:
		return nil, errors.New("unknown operation")
	}
}

//export ApexRequest
func ApexRequest(file, operation, id, cursor *C.char) *C.char {
	value, err := request(C.GoString(file), C.GoString(operation), C.GoString(id), C.GoString(cursor))
	if err != nil {
		value = map[string]string{"error": err.Error()}
	}
	data, err := json.Marshal(value)
	if err != nil {
		data = []byte(`{"error":"encoding failed"}`)
	}
	return C.CString(string(data))
}

func main() {}
