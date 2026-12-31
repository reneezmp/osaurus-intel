# Settings → Projects on Intel

Added 2026-12-31 (branch `projects-settings`), ported from upstream
`Views/Project/ProjectsView.swift` (`15d4089fe`, `c5e959d29`, `6608927f2`).
It is a second way in: the chat window keeps its own project page
(`ProjectDetailView`) and rail (`ProjectInspectorPanel`), and the sidebar is
unchanged. Upstream removed those (commit `15d4089fe`).

## Behaviour

- **Sidebar:** Capabilities → Projects, between Knowledge and Memory. Search
  entries start with `projects.`; `osaurus://settings?tab=projects` opens it.
- **List:** every project by name, with its unarchived chat count and default
  agent. **New Project** reuses the sidebar's name prompt. The row's menu has
  Open in Chat, Rename, Delete. Upstream has no search field here, so neither
  does Intel.
- **Project page:** name, default agent, instructions, knowledge collections
  (and New Collection), working folder, Shared Memory → Open in Memory,
  Delete Project.
- **Open in Chat** shows the project's page in the chat window, in the window
  that was on Settings (`ChatWindowManager.openProject`).
- A project has **no icon or colour** of its own, on Intel or upstream.

## What Delete does

`ChatWindowManager.deleteProject` → `ChatSessionsManager.deleteProject`:

- Member chats (archived too) are kept; their `projectId` is cleared, in every
  window's tabs. A chat keeps its own working folder.
- The project's record (`projects/<id>.json`), with its instructions, is
  removed.
- **Nothing else is touched:** not the folder on disk, not the knowledge
  collections, not the shared memory. The memory stays under Settings → Memory
  → Agents until it is removed there. Upstream's dialog says shared memory is
  cleared; Intel has no such purge, so the Intel dialog says it stays.

## Two places editing one project

Both Settings and the chat rail hold text drafts. A draft that nobody typed in
follows the stored value and is never written back (`ProjectTextDraft`).
Before this, the rail saved its draft whenever it disappeared, so instructions
changed elsewhere (another window) could be overwritten by the older copy. The
rail now also follows outside changes to instructions and folder.

## Differences from upstream

- Intel's page header, cards and buttons instead of upstream's 1.x settings kit.
- No Recent Folders list under Working Folder.
- No `ProjectsSettingsLink` / `pendingProjectDetailId`: nothing on Intel links
  to one project's settings (the sidebar opens the project's chat page).
- Workflows: nothing in upstream's page depends on them.
- The default-agent choices match the Intel rail (all but the built-in Osaurus
  agent), plus "Not set".

## Check by eye

Run in the app on 2026-12-31 (`M4_CHECKS_1.0.68.md`), except points 3, 5, 8 and light theme.

1. Settings → Capabilities → Projects: empty state, then New Project.
2. At the narrowest window width: header buttons move under the title; long
   names truncate.
3. Rename in Settings, then go back to chat: the sidebar shows the new name.
   Create and rename in the sidebar, then open Settings: the list matches.
4. Type instructions, leave at once (Back, another tab, Open in Chat), return:
   the text is there.
5. With the project page open in a second window, change instructions in
   Settings, then close the rail there: the new text survives.
6. Choose a working folder, New chat in the project, check the folder.
7. Delete a project with a chat and a folder: the dialog's counts are right,
   the chat is still in History, the folder is still in Finder.
8. Settings search "rename project" and "delete project" land on the field.
9. Both light and dark themes on macOS 13: rows, text editor and menu button.
