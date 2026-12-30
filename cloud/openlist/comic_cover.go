package cloudcore

// A comic's cover for the local library: its first page, read straight from the file. It shares
// nothing with the comic being read, so making covers never holds a page up.
import (
	"context"
	"errors"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
)

const comicMaxCover = 24 << 20

var errComicNoPictures = errors.New("Archive contains no pictures")
var comicCoverMu = make(chan struct{}, 1)

// comicFront picks the page on the front: the first in reading order, unless a picture named cover
// lies beside it or above it. Files a Mac leaves beside every picture are none.
func comicFront(pages []comicPage) int {
	front := -1
	for i, page := range pages {
		if strings.HasPrefix(path.Base(page.Name), ".") || strings.Contains("/"+page.Name, "/__MACOSX/") {
			continue
		}
		if front < 0 {
			front = i
		}
		base := strings.ToLower(path.Base(page.Name))
		folder := path.Dir(page.Name)
		if strings.TrimSuffix(base, path.Ext(base)) == "cover" &&
			(folder == "." || strings.HasPrefix(path.Dir(pages[front].Name)+"/", folder+"/")) {
			return i
		}
	}
	return front
}

func comicCover(ctx context.Context, file io.ReaderAt, size int64, name string) ([]byte, error) {
	c, e := comicIndex(&comicSource{ctx: ctx, file: file, size: size}, name, "")
	if e != nil {
		return nil, e
	}
	front := comicFront(c.pages)
	if front < 0 {
		return nil, errComicNoPictures
	}
	if c.pages[front].encrypted {
		return nil, errComicPassword
	}
	if c.pages[front].Size > comicMaxCover {
		return nil, errComicLimit
	}
	return c.read(front)
}

// A drive that stops answering is not a comic without a cover.
type comicCoverFile struct {
	*os.File
	failed error
}

func (f *comicCoverFile) ReadAt(p []byte, off int64) (int, error) {
	n, e := f.File.ReadAt(p, off)
	if e != nil && e != io.EOF {
		f.failed = e
	}
	return n, e
}

// comicCoverRoutes answers with the picture in a file of the caller's folder. "none" says this comic has
// no cover to show, now or later. An error says nothing about the comic.
func comicCoverRoutes(api *gin.Engine) {
	api.POST("/comic-cover", func(g *gin.Context) {
		var q struct {
			File  string `json:"file"`
			Cache string `json:"cache"`
		}
		answer := func(key, value string) { g.JSON(200, gin.H{"code": 200, "data": gin.H{key: value}}) }
		if g.ShouldBindJSON(&q) != nil || !filepath.IsAbs(q.File) || !filepath.IsAbs(q.Cache) {
			answer("error", "Cover request invalid")
			return
		}
		ctx, cancel := context.WithTimeout(g.Request.Context(), 20*time.Second)
		defer cancel()
		opened, e := os.Open(q.File)
		if e != nil {
			answer("error", "Comic unavailable")
			return
		}
		defer opened.Close()
		info, e := opened.Stat()
		if e != nil || !info.Mode().IsRegular() {
			answer("error", "Comic unavailable")
			return
		}
		file := &comicCoverFile{File: opened}
		data, e := comicCover(ctx, file, info.Size(), q.File)
		if e != nil {
			if file.failed != nil || ctx.Err() != nil {
				answer("error", "Comic could not be read")
			} else if errors.Is(e, errComicNoPictures) {
				answer("none", e.Error())
			} else {
				answer("none", comicError(e, ""))
			}
			return
		}
		picture, e := os.CreateTemp(q.Cache, "cover-")
		if e == nil {
			_, e = picture.Write(data)
			if closed := picture.Close(); e == nil {
				e = closed
			}
			if e != nil {
				os.Remove(picture.Name())
			}
		}
		if e != nil {
			answer("error", "Cover could not be written")
			return
		}
		answer("path", picture.Name())
	})
}
