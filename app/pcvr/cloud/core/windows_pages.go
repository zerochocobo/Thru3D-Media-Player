// Compiled in the Windows build tree with the original OpenList comic reader.
// The selected handle, index and decompressed page never enter a web server.
package cloudcore

import (
	"context"
	"os"
)

const maxWindowsPage = 32 << 20

type WindowsPages struct{ session *comicSession }

func (b *WindowsPages) Open(f *os.File, size int64, title, password, key string) map[string]any {
	s := &comicSource{ctx: context.Background(), size: size, windowsFile: f}
	c, e := comicIndex(s, title, password)
	if e == nil {
		// Enforce the pipe budget before password verification can decompress a page.
		for _, p := range c.pages {
			if p.Size > maxWindowsPage {
				return map[string]any{"state": "error", "error": errComicLimit.Error()}
			}
		}
		for i, p := range c.pages {
			if p.encrypted {
				_, e = c.page(i)
				break
			}
		}
		if e == nil && c.verifyFirst && len(c.pages) > 0 {
			_, e = c.page(0)
		}
		c.windowsPage = nil
	}
	if e != nil {
		return map[string]any{"state": "error", "error": comicError(e, password)}
	}
	b.session = c
	return map[string]any{"state": "ready", "entries": c.listing(key), "session": key}
}

func (b *WindowsPages) Read(index int) ([]byte, string) {
	c := b.session
	if c == nil || index < 0 || index >= len(c.pages) || c.pages[index].Size > maxWindowsPage {
		return nil, errComicLimit.Error()
	}
	c.source.reads, c.source.bytes = 0, 0
	_, e := c.page(index)
	p := c.windowsPage
	c.windowsPage = nil
	return p, comicError(e, "")
}
