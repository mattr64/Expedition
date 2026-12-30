# Expedition

A web browser for iPhone and iPad, made with the folding iPhone Duo in mind. Unfold it and you can have two websites open side by side.

[Get it on the App Store](https://apps.apple.com/app/expedition-web-browser/id6840836136). It's free.

- **Split View** puts two websites next to each other, for comparing flights, or keeping a recipe open while you order the ingredients.
- **Everything is at the bottom.** The address bar, tabs and menu are one small bar you can reach with your thumb, and it slides away as you scroll.
- **Page zoom for each way you hold it.** Folded, one page and Split View each remember their own.
- **It blocks many common ads and trackers.** You can allow them for a single site if it needs them.
- **It doesn't collect anything.** There's no account, no analytics and no server. History, bookmarks and tabs stay on your device.
- **There's a raccoon.** He's called Jimothy. You can turn him off in Settings, but he'd rather you didn't.

## Build it

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate
open Expedition.xcodeproj
```

`project.yml` is the source of truth, so change that instead of the Xcode project. To run it on your own device, put your team in `DEVELOPMENT_TEAM`.

## Where things are

| Folder | What's in it |
| --- | --- |
| `Expedition/App` | Starting up, and the keyboard |
| `Expedition/Browser` | Tabs, downloads, dialogs and blocking |
| `Expedition/Views` | Everything you see |
| `Expedition/Data` | Settings, bookmarks and devices on your home network |
| `ExpeditionUITests` | Tests that use the app in a simulator |
| `Design` | Jimothy's artwork |

## Licence

The code is [MIT licensed](LICENSE), so you're welcome to reuse it.

That doesn't cover Jimothy, in the app or on its icon. The name was coined by someone in Seattle and he's become a meme, so he isn't mine to license.
