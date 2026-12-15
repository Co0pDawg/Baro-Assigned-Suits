# Publishing to the Steam Workshop

The in-game steps for Barotrauma 1.15.38.1. One package:

| Package (filelist `name` = Workshop title) | LocalMods folder | Page | Preview |
|---|---|---|---|
| `Assigned Suits` | `AssignedSuits` | `description.bbcode` | `preview.png` (drawn by `tools/make_preview.py`) |

`modversion` is 1.0.1. UI names in quotes are the game's English texts, cited as `EnglishVanilla.xml:<line>`
(in `<Barotrauma>/Content/Texts/English/`). Names marked *(Steam)* are Steam's own web pages, not game texts.

## Before you start

- [ ] The in-game checks in `TESTING.md` pass. Don't upload before they do.
- [ ] From the repo root, all four are green:

  ```
  lua tests/run_tests.lua
  pwsh -NoProfile -File tools/run_moonsharp.ps1
  luacheck --config tests/.luacheckrc AssignedSuits/Lua tests/run_tests.lua
  pwsh -NoProfile -File tests/check_xml.ps1 -GameDir "<Barotrauma install>"
  ```
- [ ] `<Barotrauma>/LocalMods/AssignedSuits` matches the repo's `AssignedSuits` folder. If it doesn't, copy the
  folder over it.
- [ ] `docs/workshop/preview.png` exists (512x512, under 1 MB; the game refuses a larger file,
  `EnglishVanilla.xml:230`). To redraw it: `python tools/make_preview.py docs/workshop/preview.png` (needs Pillow).
  It is drawn from shapes only, so it is committed.

### Two things the publish button does to the filelist

- **The Title becomes the package name.** The Title box starts with the package name, and the published copy's
  filelist gets `name` = the Title. Leave the Title as `Assigned Suits`.
- **The LocalMods filelist is rewritten.** After a publish the game saves the LocalMods filelist again with the
  new `steamworkshopid`, and can set `gameversion` to the running game.

## 1. Publish as Hidden

1. Main menu: "Mods" (`settingstab.mods`, `EnglishVanilla.xml:177`).
2. The "Publish" tab (`workshopmenutab.publish`, `EnglishVanilla.xml:277`).
3. Under "Not published" (`EnglishVanilla.xml:285`), select **Assigned Suits**.

## 2. Fill in the form

| Field | Text key | Value |
|---|---|---|
| "Preview Image", "Browse..." | `EnglishVanilla.xml:205-206` | `docs/workshop/preview.png` |
| "Title" | `EnglishVanilla.xml:201` | Leave it: `Assigned Suits` |
| "Description" | `EnglishVanilla.xml:202` | Paste all of `docs/workshop/description.bbcode` |
| "Mod version" | `EnglishVanilla.xml:283` | Check it reads `1.0.1`, the filelist's `modversion` |
| "Change note" | `EnglishVanilla.xml:211` | `1.0.1: bots sent out by Crew Initiative orders now follow suit ownership too (own suit, then an unassigned one, then another crew member's), while every usable suit aboard holds the pressure; new setting rankForOtherMods. Suits not aboard (worn by a station resident, left at a station or wreck, or loose outside) are now listed separately as not aboard and no longer hold a home locker slot, while keeping their owner and home for when they return (once you leave the station they are not loaded and appear in neither list). Station residents no longer take your assigned suits (new setting protectFromResidents). For Barotrauma 1.15.38.1.` |
| "Tags" | `EnglishVanilla.xml:9471-9472` | "Gameplay mechanics", "QOL" |
| "Visibility" | `EnglishVanilla.xml:259`, `263` | "Hidden" |

Tags must come from the game's list (`EnglishVanilla.xml:239-248`, `9464-9477`). Leave "Client-side" and
"Server-side" off: the mod runs on the server and on every client.

Then press "Publish item" (`EnglishVanilla.xml:215`). On success the game says "... is now available in the
Steam Workshop!" (`EnglishVanilla.xml:227`). If the item needs the Workshop legal agreement, the game opens it
in the Steam overlay; accept it.

On the item's Steam page *(Steam)*, add **Lua For Barotrauma** (2559634234) under "Required Items".

## 3. Record the Workshop id

Open `<Barotrauma>/LocalMods/AssignedSuits/filelist.xml`, check it now has a `steamworkshopid="..."` attribute,
and write the id in the table at the end of this file. Add the same attribute to the repo's
`AssignedSuits/filelist.xml`, so copying the folder over LocalMods later keeps the id: a copy without it would
make the game publish a new Workshop item instead of updating this one.

## 4. Subscribe test

1. "Mods", then "Installed mods" (`EnglishVanilla.xml:275`). Disable the LocalMods copy first.
2. The game installs the Workshop copy right after the publish, so it should already be listed. Subscribe to the
   Hidden item on Steam only if it is missing (the owner can see Hidden items).
3. Enable it with Lua For Barotrauma, start a round and open the console (F3): the line
   `[AssignedSuits] loaded (v1.0.1, singleplayer)` appears and no red line mentions `AssignedSuits`. Run
   `assignedsuits`: no patch shows `OFF` or `FAILED`. Press F7 on a suit and F8 once each way.
4. Disable the Workshop copy and enable the LocalMods copy again for development.

## 5. Switch to Public

Set the item's visibility to Public on its Steam page *(Steam)*, or in the game: "Publish" tab, select the item
under "Published" (`EnglishVanilla.xml:284`), "Visibility" "Public" (`EnglishVanilla.xml:261`), then "Update"
(`EnglishVanilla.xml:314`).

## 6. After it is public

- Give Mod Support Bot the Workshop link.
- Large Diving Suit Locker's page names Assigned Suits as text only; replace it with the Workshop link (step 7 of
  that repo's `docs/workshop/PUBLISHING.md`).
- Send the KAIO author the link with `KAIO-INTEGRATION.md`.

## 7. Updating later

1. For a change, bump `modversion` in `AssignedSuits/filelist.xml` and `AssignedSuits.VERSION` in
   `AssignedSuits/Lua/Autorun/init.lua` (TESTING check 0 quotes it), and add a `CHANGELOG.md` entry.
2. Copy the repo's package folder over LocalMods (the `steamworkshopid` in the repo filelist keeps the item the
   same).
3. "Mods", "Publish" tab, select the item under "Published". Check "Mod version": the game adds 1 to the last
   number when the version equals the Workshop copy's. Write a change note and press "Update"
   (`EnglishVanilla.xml:314`).

## Workshop ids

| Package | `steamworkshopid` |
|---|---|
| Assigned Suits | (not published yet) |
