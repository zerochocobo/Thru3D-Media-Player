package cloudcore

import (
	"context"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/gin-gonic/gin"
)

type hidden115Driver interface {
	PlayerHidden(context.Context, string, string, string, string) ([]model.Obj, int64, int64, bool, model.Obj, error)
}

type hiddenCopy115 interface {
	PlayerCopyContext(context.Context, string) (context.Context, context.CancelFunc, error)
	PlayerCopyPage(context.Context, string, string, string, int64) ([]model.Obj, int64, error)
}

// This picker has its own offset. Only folders cross the JNI boundary.
func copyFolders115(ctx context.Context, d hiddenCopy115, owner, remote, id string, offset int64) (gin.H, error) {
	rows, total, err := d.PlayerCopyPage(ctx, owner, remote, id, offset)
	if err != nil {
		return nil, err
	}
	items := make([]gin.H, 0, len(rows))
	next := offset + int64(len(rows))
	if next >= total {
		next = -1
	}
	for _, row := range rows {
		if !row.IsDir() {
			// 115 lists directories first (fc_mix=0).
			next = -1
			continue
		}
		flag, ok := row.(interface{ PlayerHiddenFlag() bool })
		if !ok {
			return nil, errUploadFolder
		}
		items = append(items, gin.H{"name": row.GetName(), "id": row.GetID(), "hidden": flag.PlayerHiddenFlag()})
	}
	return gin.H{"items": items, "next": next}, nil
}

// JNI-only. Never log the submitted key or return a provider's response.
func hidden115(c *gin.Context) {
	var req struct {
		Mount, Owner, Action, Key, ID, Path string
		Offset                              int64
	}
	if c.ShouldBindJSON(&req) != nil {
		cloudError(c)
		return
	}
	s, _, err := targetStorage(cloudTarget{Mount: req.Mount, Path: "/"}, false)
	if err != nil || s.Config().Name != "115 Client" {
		cloudError(c)
		return
	}
	d, ok := s.(hidden115Driver)
	if !ok {
		cloudError(c)
		return
	}
	ctx, cancel := context.WithTimeout(c.Request.Context(), 35*time.Second)
	defer cancel()
	if req.Action == "copy_folders" {
		picker, ok := s.(hiddenCopy115)
		if !ok {
			cloudError(c)
			return
		}
		data, err := copyFolders115(ctx, picker, req.Owner, req.Path, req.ID, req.Offset)
		if err != nil {
			cloudError(c)
			return
		}
		c.JSON(200, gin.H{"code": 200, "data": data})
		return
	}
	rows, total, offset, parent, selected, err := d.PlayerHidden(ctx, req.Owner, req.Action, req.Key, req.ID)
	if err != nil {
		cloudError(c)
		return
	}
	// A successful relock has no selected folder or playback ticket.
	if req.Action == "close" {
		c.JSON(200, gin.H{"code": 200, "data": gin.H{}})
		return
	}
	if selected == nil {
		cloudError(c)
		return
	}
	if !selected.IsDir() {
		video, ok := selected.(interface{ PlayerVideo() (model.Obj, string) })
		if !ok {
			cloudError(c)
			return
		}
		file, publicPath := video.PlayerVideo()
		remote := publicPath
		if remote == "" {
			remote = "/" + file.GetName()
		}
		location, err := playbackLeaseURL(s, req.Mount, remote, file)
		if err != nil {
			cloudError(c)
			return
		}
		c.JSON(200, gin.H{"code": 200, "data": gin.H{"stream": location, "size": file.GetSize(), "name": file.GetName(), "public_path": publicPath}})
		return
	}
	items := make([]gin.H, 0, len(rows))
	for _, row := range rows {
		flag, ok := row.(interface{ PlayerHiddenFlag() bool })
		if !ok {
			cloudError(c)
			return
		}
		items = append(items, gin.H{"name": row.GetName(), "id": row.GetID(), "folder": row.IsDir(), "hidden": flag.PlayerHiddenFlag()})
	}
	c.JSON(200, gin.H{"code": 200, "data": gin.H{"items": items, "folder_name": selected.GetName(), "parent": parent, "total": total, "offset": offset}})
}
