# Provider icon sources and modifications

Prepared 2026-10-26 for identifying connected services in Thru3D. These are
third-party product marks; the WebDAV pictogram is original to this project.
The retained SVG, PNG and JPEG files provide the original artwork.

| Mark | Retained source | Upstream source / credit |
| --- | --- | --- |
| FN Media (飞牛影视) | `fnos-brand.png` | Blue tile with the white horn mark from the [fnOS website](https://fnnas.com/), supplied as an embedded 276 × 277 PNG. Menu preparation adds transparent padding around the original pixels. |
| 115 | `115.svg` | [115 official website](https://115.com/), [official SVG](https://w.115.com/m_r/web/static/images/icon_logo_cloud_darkblue.svg) |
| Emby | `emby.svg` | [Simple Icons / Emby](https://github.com/simple-icons/simple-icons/blob/develop/icons/emby.svg), CC0-1.0 |
| Jellyfin | `jellyfin.svg` | [Jellyfin UX / flat icon](https://github.com/jellyfin/jellyfin-ux/blob/master/logos/SVG/jellyfin-icon--flat-on-dark.svg), CC BY-SA 4.0 |
| Plex | `plex.svg` | [selfh.st icons](https://github.com/selfhst/icons/blob/main/svg/plex-dark.svg), CC BY 4.0 |
| Stash | `stash.svg` | [Stash project](https://github.com/stashapp/stash/blob/develop/ui/v2.5/public/stash_icon.svg), project AGPL-3.0 |
| XBVR | `xbvr-original.png`, `xbvr.svg` | [XBVR project icon](https://github.com/xbapps/xbvr/blob/master/ui/public/icons/xbvr-512.png); vector reconstruction of its white wordmark |
| Baidu Netdisk | `baidu.svg` | [Arcticons Team](https://github.com/Arcticons-Team/Arcticons/blob/main/icons/white/baidu_netdisk.svg), GPL-3.0 |
| Aliyun Drive | `aliyun.svg` | [Arcticons Team](https://github.com/Arcticons-Team/Arcticons/blob/main/icons/white/alibaba_cloud_disk.svg), GPL-3.0 |
| Quark Netdisk | `quark.svg` | [Arcticons Team](https://github.com/Arcticons-Team/Arcticons/blob/main/newicons/quark_cloud_drive.svg), GPL-3.0 |
| OneDrive | `onedrive.svg` | [selfh.st icons](https://github.com/selfhst/icons/blob/main/svg/microsoft-onedrive-2018-dark.svg), CC BY 4.0 |
| WebDAV | `webdav.svg` | Original globe / bidirectional transfer pictogram, project GPL-3.0 |
| Thunder Cloud Drive | `thunder.svg` | [Thunder Cloud official website](https://pan.xunlei.com/), [official combined SVG](https://static-pan.xunlei.com/_nuxt/dist/client/img/logo-pan-mix.9caf949.svg); vendor product mark |
| GuangYaPan | `guangya-original.png`, `guangya.svg` | [GuangYaPan official website](https://www.guangyapan.com/), [official logo PNG](https://www.guangyapan.com/static/image/brand_logo_text.b577b15911.png); vector reconstruction of its white mark; vendor product mark |
| PikPak | `pikpak-original.png`, `pikpak.svg` | [PikPak official website](https://mypikpak.com/), [official app icon PNG](https://mypikpak.com/android-chrome-512x512.png); vector reconstruction of its white mark; vendor product mark |
| BitQiu Drive (比特球云盘) | `bitqiu.jpg` | [BitQiu on the App Store](https://apps.apple.com/cn/app/id1388178609), published by Hubei Shengtian Network Technology Co., Ltd. Original 512 × 512 app icon. |
| China Mobile Cloud Drive (中国移动云盘) | `mobile139.png` | [China Mobile Cloud Drive](https://yun.139.com/w/) [official site icon](https://yun.139.com/w/static/img/LOGO.png). Original 80 × 80 PNG. |

BitQiu and China Mobile Cloud Drive were added on 2026-12-14. The player
retains both official files unchanged, fits the tiles within the menu's
standard icon margin at runtime and preserves their colors in every theme.
The marks belong to their respective owners.

`tools/Prepare-ProviderIcons.py` reproducibly creates the runtime vectors in
`app/godot/assets/provider-icons/`. Changes: remove application tile backgrounds
and editor/filter metadata, convert visible geometry to white, increase the
three line-art marks' stroke width, and centre/scale each mark into a common
128 x 128 transparent canvas. Plex uses the source's chevron cutout as a positive
mark. XBVR's wordmark is reconstructed as paths, without its magenta tile.
The existing ray-menu renderer supplies a neutral gray/white foreground and
mipmaps; no raster matte or remote request is used at runtime.

Thunder was added 2026-11-17: retain the official combined SVG, extract only the
bird path (`p-id=3065`), remove the blue tile and wordmark, and centre on a
transparent canvas. The renderer draws this vector in source-derived brand blue
(`#3F85FF`, with existing contrast adjustment) on light themes and white on dark
themes. The source asset supplies no separate artwork license;
no trademark grant is asserted.

GuangYaPan was added 2026-11-24: the official site publishes only raster logos,
so the white duck mark is traced from the retained official PNG, without its
orange tile or wordmark. The renderer draws it in the tile's orange on light
themes and white on dark themes. No separate artwork license is supplied;
no trademark grant is asserted.

PikPak was added 2026-12-03: the official site publishes only raster app icons,
so the white box-with-face mark is traced from the retained 512 x 512 official
PNG, without its blue tile. The renderer draws it in the tile's blue on light
themes and white on dark themes. No separate artwork license is supplied;
no trademark grant is asserted.

Upstream license texts are retained in the `LICENSE-*.txt` files in this directory.
Packaged attribution is in
`third_party/player-licenses/provider-icons.txt`. Product names and marks remain
associated with their respective owners; collection licenses do not transfer
trademark rights or imply endorsement.

The123 cloud entry uses a project-drawn numeric glyph through provider_icons.gd/ray_menu.gd; no new image source or license is introduced. OAuth credentials, account records and personal provider data are excluded.
