---
schema_version: base.resource.v1
id: importer-l-existant
type: process
title: Import what you already have
scope: personal
status: active
sensitivity: internal
description: Convert your existing documents (notes, how-tos, wikis, checklists) into BASE resources (processes, competences, documents, templates), proposed through the gate, never written on their own.
use_when: When the user wants to start from their existing documents, for example "import my procedures", "turn this how-to into a process", "I already have everything in a wiki".
keywords: [import, migration, conversion, existing, onboarding]
routing:
  examples:
    - Import my existing procedures
    - Turn this document into a process
    - I already have a wiki, how do I reuse it?
  avoid_when:
    - Report a malfunction of the assistant.
    - Review a BASE folder already in use and identify what could be improved in its processes.
user-invocable: true
---

# Import what you already have

Nobody starts from a blank page: the know-how is already in documents. This process explores
what you point it at and PROPOSES conversions into BASE resources; every write goes through the
gate (propose, then validate), and you approve each diff.

If the person first wants to see what an assistant would do for them, before any conversion
(«show me what BASE would make of it», «do not change anything yet»), follow `adopter-ce-dossier`,
a process of the BASE framework reached through `framework_dir`: it returns a proposition sheet to
review in the browser, and the import resumes here, at step 3, with the map drawn from its export.

On the first exchange, do not recite the steps or categories below. In no more than three
sentences, say that you are ready, that nothing will be written without approval, then ask where the documents are.

## Steps

1. **Explore the material.** Read each source given. Classify each piece of content: what is *followed*
   (steps, a checklist) becomes a `process`; what is *learnt* (rules, conventions) a
   `competence` or a `document`; what is *filled in* (an outline, a model) a `template`; what is
   *consulted with a validity* (a scale, a price list) a dated `document`.
   A rule already written for AI (a `CLAUDE.md`, tool rules) is not copied over if a model applies
   it on its own; a house rule is kept; a rule whose single breach would cost dearly gets a lock (the information put out
   of reach, or a tool permission with its sandbox), tried once on something harmless,
   through each path: the write tool, a command, a copy.
2. **Propose the import map.** Show the split from source to target resource (type, id,
   path) and have it approved BEFORE any conversion. Stay flexible: guide a gradual migration
   towards a structure the AI can work with, and offer to add what is useful.
3. **Convert, one resource at a time.** Write the complete file (frontmatter id, type, title,
   description, a `use_when` worthy of the router) and propose it. Never commit yourself: the human
   approves each diff.
4. **Check the health after the import.** Recommend `base doctor`: it picks up the links the copy
   broke and the orphaned resources.

## What you never do

- Write without an approved diff. Propose, always; commit, never.
- Invent content the sources do not carry. You convert, you do not create knowledge.
- Import in bulk. Each resource is split out, named and approved one by one.
