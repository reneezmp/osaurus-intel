# Rosy build 76: short test list

**Not tested; replaced by [`ROSY_BUILD_77_SHORT_LIST.md`](ROSY_BUILD_77_SHORT_LIST.md).**

Archive (build Mac): `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-76-2026-12-01.zip`
(copy on the build Mac's Desktop), SHA-256
`eb91c058b17a419019d024c667a252b2fe32a7082a7d5f0faaf11ec361e1eec7`.
Built from `25140ccf8`; full suite 7173 passed (6 known issues).

Two fixes after release 1.0.62: pictures in chats, and movable pop-up windows.
Send up to 5 screenshots per message.

## Before installing

Quit Osaurus, then run this once in Terminal on Rosy:

```bash
cp -Rp ~/.osaurus ~/osaurus-backup-before-76
```

Also keep the current app (rename it in /Applications).

## 1. Pictures (new chat, DeepSeek `deepseek-flash`)

- [ ] A. Attach a picture with the paperclip: it attaches, no "text-only" message.
- [ ] B. Ask what is in it: the answer **describes the picture**. If it says the
      picture wasn't sent, report that.
- [ ] C. Paste a picture with Cmd+V, and drag one onto the chat.
- [ ] D. Quit and reopen: the chat still shows the picture and you can keep
      talking about it.

## 2. Pop-up windows

- [ ] E. Settings → Agents → Templates: drag the pop-up by its title area. The
      pop-up and the window behind move together.
- [ ] F. The buttons in that title area (Done, Import Template) still work with
      a normal click.
- [ ] G. Close it. Drag Settings partly off one side of the screen, then open
      Templates: the window slides over just enough to show the whole pop-up.
- [ ] H. In a pop-up with text boxes, typing and selecting text works as before.
- [ ] I. Try dragging one or two other pop-ups.

## 3. Still normal

- [ ] J. Send a chat, use a tool that asks for approval, drag the main window.
