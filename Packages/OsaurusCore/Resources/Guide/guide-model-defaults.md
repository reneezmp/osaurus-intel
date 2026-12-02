---
title: Model Defaults
summary: One page for every "which model does Osaurus use for this job" choice: Orchestrator, Core, Compaction, Subagent and image models, plus shortcuts to speech and memory search.
order: 31
---

# Model Defaults

Models → **Model Defaults** gathers the choices of which model does which job. Each row edits the same setting as the page where it used to live, so changing it here or there is the same change. Agents can still pick their own chat model in their settings; these are the fallbacks and shared jobs.

## The rows

- **Orchestrator Model**: used for the built-in agent's chats, and copied to new agents. Unset uses the default chat model.
- **Core Model**: writes chat titles and follow-up questions, and handles memory, agent descriptions and transcription cleanup. Unset uses the chat's model for titles and follow-ups and an available model for the rest. Text models only.
- **Compaction Model**: summarizes older messages when you compact a chat. Unset uses the chat's current model. Text models only.
- **Subagent Model**: runs every agent the Orchestrator delegates to on this model. It must also be admitted under Orchestrator → Delegation, or the run is refused. Unset uses each agent's own model.
- **Image Generation Model**: used for image requests to the local server that name no model. Such a request must still allow spending (see Server and API).
- **Text-to-Speech Model** and **Memory Search Model**: shown as a summary of what is set (system voices or a server model; keyword search, a cloud model or the on-device embedding model) with an **Open** button to their own pages, which have more options.

A model the page can't list right now (a provider offline) stays selected and is not overwritten. If a save fails, the page says so and the previous choice stays in force.

## What is not here

App-wide video, image-edit and Computer Use models, and the on-device speech and privacy models, are not on this page in this build; each agent picks its image and video models in its own settings. Cloud models need a connected provider (see Cloud Models and Providers).
