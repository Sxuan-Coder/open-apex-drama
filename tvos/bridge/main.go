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
		p, err := c.Discover(ctx, sdk.DiscoverOptions{Channel: id, Cursor: cursor})
		if err != nil {
			return nil, err
		}
		return page{p.Items, next(p.HasMore, p.Cursor)}, nil
	case "detail":
		return c.GetSeries(ctx, id)
	case "seasons":
		return c.Seasons(ctx, id)
	case "filters":
		return c.ShortFilterPanel(ctx, id)
	case "filter":
		var selections map[string][]string
		if err := json.Unmarshal([]byte(id), &selections); err != nil {
			return nil, err
		}
		p, err := c.ShortFilter(ctx, sdk.ShortFilterQuery{Selections: selections, Cursor: cursor})
		if err != nil {
			return nil, err
		}
		return page{p.Items, next(p.HasMore, p.Cursor)}, nil
	case "suggest":
		return c.Suggest(ctx, id)
	case "hot":
		p, err := c.HotSearch(ctx)
		if err != nil {
			return nil, err
		}
		var items []model.SeriesSummary
		for _, board := range p.Boards {
			for _, row := range board.Items {
				if row.SeriesID != "" {
					items = append(items, model.SeriesSummary{ID: row.SeriesID, Title: row.Title, CoverURL: row.CoverURL, EpisodeCount: row.EpisodeCount})
				}
			}
		}
		return page{items, ""}, nil
	case "rank":
		var choice struct {
			Content string
			Board   string
		}
		if id != "" {
			if err := json.Unmarshal([]byte(id), &choice); err != nil {
				return nil, err
			}
		}
		p, err := c.ShortRank(ctx, sdk.ShortRankQuery{Cursor: cursor, Content: choice.Content, Board: choice.Board})
		if err != nil {
			return nil, err
		}
		type rankedSeries struct {
			model.SeriesSummary
			Position int `json:"position"`
		}
		var items []rankedSeries
		for _, row := range p.Items {
			if row.SeriesID != "" {
				items = append(items, rankedSeries{model.SeriesSummary{ID: row.SeriesID, Title: row.Title, CoverURL: row.CoverURL, EpisodeCount: row.EpisodeCount}, row.Position})
			}
		}
		return struct {
			page
			Contents []model.RankContent `json:"contents"`
		}{page{items, next(p.HasMore, p.Cursor)}, p.Contents}, nil
	case "recent":
		p, err := c.NewReleases(ctx, sdk.NewReleaseQuery{Date: id, Cursor: cursor})
		if err != nil {
			return nil, err
		}
		var items []model.SeriesSummary
		for _, row := range p.Items {
			if row.SeriesID != "" {
				items = append(items, model.SeriesSummary{ID: row.SeriesID, Title: row.Title, CoverURL: row.CoverURL, EpisodeCount: row.EpisodeCount, Description: row.Description})
			}
		}
		return page{items, next(p.HasMore, p.Cursor)}, nil
	case "comments":
		var q struct {
			Series  string
			Episode string
		}
		if err := json.Unmarshal([]byte(id), &q); err != nil {
			return nil, err
		}
		p, err := c.ListDanmaku(ctx, q.Series, q.Episode, sdk.DanmakuOptions{Cursor: cursor})
		if err != nil {
			return nil, err
		}
		return page{p.Items, next(p.HasMore, p.Cursor)}, nil
	case "search":
		p, err := c.Search(ctx, id, sdk.SearchOptions{Cursor: cursor})
		if err != nil {
			return nil, err
		}
		// Search summaries can omit artwork. Resolve the visible page in one batch.
		var ids []string
		for _, item := range p.Items {
			if item.ID != "" && item.CoverURL == "" {
				ids = append(ids, item.ID)
			}
		}
		if len(ids) > 0 {
			if details, err := c.GetSeriesBatch(ctx, ids); err == nil {
				covers := make(map[string]string)
				for _, detail := range details {
					if detail.Series != nil {
						covers[detail.Series.ID] = detail.Series.CoverURL
					}
				}
				for i := range p.Items {
					if p.Items[i].CoverURL == "" {
						p.Items[i].CoverURL = covers[p.Items[i].ID]
					}
				}
			}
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
