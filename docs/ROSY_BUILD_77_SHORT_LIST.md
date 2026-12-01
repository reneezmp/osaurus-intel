# Rosy build 77: short test list

Archive (build Mac): `build/rosy-deploy/Osaurus-Intel-RC-1.0.62-77-2026-12-01.zip`,
copy on the build Mac's Desktop. SHA-256
`64514bb30e5a654f432b7033c29e10f43322e7f02598e143311604082f38cb05`.
Built from `da7fb2563` (code of `94d65a338`, where the full suite passed: 7225).
The test-runner hang fix is not in this build.

Everything since release 1.0.62. Build 76 was skipped; its checks are sections
1 and 2. Send up to 5 screenshots per message.

## Before installing

Quit Osaurus, then run this once in Terminal on Rosy:

```bash
cp -Rp ~/.osaurus ~/osaurus-backup-before-77
```

Also keep the current app (rename it in /Applications).

## 1. Pictures (new chat, DeepSeek `deepseek-flash`)

- [ ] A. Attach a picture with the paperclip: no "text-only" message.
- [ ] B. Ask what is in it: the answer **describes the picture**.
- [ ] C. Paste a picture with Cmd+V, and drag one onto the chat.
- [ ] D. Quit and reopen: the picture is still in the chat.

## 2. Pop-up windows

- [ ] E. Settings → Agents → Templates: drag the pop-up by its title area. It
      moves, with the window behind.
- [ ] F. Done and Import Template still work with a normal click.
- [ ] G. Drag Settings partly off one side of the screen, then open Templates:
      it slides fully into view.
- [ ] H. In a pop-up with text boxes, typing and selecting text work.

## 3. Settings search and Model Defaults

- [ ] I. Search settings for `hotky`: Global Hotkey appears.
- [ ] J. Search `general timeout`: something relevant appears.
- [ ] K. Settings → Models → Model Defaults: the rows look right, pickers are
      readable (no white or blank controls).
- [ ] L. Set the Core Model there to DeepSeek `deepseek-flash`: General shows
      the same. A new chat gets a real title, and follow-up suggestions still
      appear if you use them.

## 4. Read-only working folder (use a throwaway folder)

- [ ] M. Settings → Agents → an agent → Configure → Default Working Folder: turn
      on Read Only.
- [ ] N. New chat: it can list and read a file.
- [ ] O. Ask it to create or change a file: it says the folder is read only, and
      nothing changes.
- [ ] P. Turn Read Only off: creating the file works (with the usual approval).

## 5. Agent settings

- [ ] Q. First check your agents' switches (Computer Use, Browser Use, image and
      video, AppleScript, delegation): 1.0.62 could reset them when the agent
      editor saved.
- [ ] R. Turn one of those on, change the agent's description, wait a few
      seconds, reopen: the switch is still on.
- [ ] S. Only if you use Claude Code: an agent on it with Osaurus tools on can
      use Osaurus help.

## 6. Still normal

- [ ] T. Send a chat, approve a tool, drag the main window.
