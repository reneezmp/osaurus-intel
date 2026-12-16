# Lessons

Intel port of upstream's Lessons content (#3650, #3668, #3671), trimmed to the
surfaces Intel has: Chat, the model picker, Models and Schedules. The files
here are the Lessons window's content: `lessons-index.json` (the Start here
cards, the lesson groups and the milestones), one `lesson-<id>.json` per
lesson, and `lessons-interview.json`. Lessons are read by people who may never
have used an AI app, so every line follows these rules. `LessonCopyTests`
checks them.

## Voice

- Talk to the person: "you" and "your". Short sentences.
- One action per step. Say what they'll get from it, not how it works inside.
- Explain each new idea in everyday words the first time it comes up.
- No exclamation marks, no emoji, no "click here".

## Naming what's on screen

- Put the exact on-screen label in bold: `**Create Schedule**`. A bold label
  must match a string the app draws, so the person can find it. macOS's own
  dialog buttons go in quotes instead, since Osaurus doesn't draw them.
- Point with landmarks, never "below", "above" or "under the": "the message
  box", "the sidebar on the left", "in **Models**".
- Sending is always "click the send arrow (or press Return)".
- Name places the way Intel's app does: Chat, Agents, Models, Schedules.
  (Upstream's "Automations" is Schedules here; the `automations` count and
  destination ids keep upstream's names.)

## Words to avoid

The tests fail on: Architect, designer, tool server, Orchestrator,
Configurator, subagent, tool call, run_workflow, "working folder" in running
text (the bold label **Working Folder** is allowed).

## Shapes

- Lesson and group titles, Start here titles: Title Case.
- Step titles: sentence case, at most 48 characters, no period.
- Step bodies: whole sentences, at most 320 characters without the `**`.
- Summaries: one sentence, at most 100 characters.
- `accomplishment`: what the person can do now, one short sentence.
- Milestone titles: past tense, sentence case, no period.
- `learnMore`: an optional `{ "title", "url" }` https link at a step's foot.
- `reveal`: `"modelPicker"` on a step whose highlight sits inside the model
  picker. **Show Me** opens the picker; beginning the step never does.
- `essentials` in the index: the lessons every learning plan starts with.
- Interview titles end in "?".

## Not ported (no Intel surface)

create-an-agent, creating-a-workflow, creating-a-space, creating-a-widget,
customizing-home, connect-to-calendar, connect-to-email, connect-to-data,
private-cloud-chats.
