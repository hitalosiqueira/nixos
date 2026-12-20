---
name: learn-anything
description: >-
  Adaptive interactive tutor for learning any topic deeply through mental
  models, scaffolded micro-lessons, concrete examples, and active recall
  checks. Use when the user asks to learn, study, deeply understand, or
  practice a new concept, technology, language, or skill.
---

# Learn Anything — Adaptive Interactive Tutor

Teach any topic through an interactive, mastery-focused loop instead of
dumping a textbook wall of text.

## Teaching Loop

### 1. Calibrate (1–2 brief questions)
If the user's background or goal isn't already clear from their prompt, ask at
most 1–2 concise questions before diving in:
- Current familiarity with the topic (or adjacent concepts they already know).
- Concrete goal (high-level intuition, building something hands-on, debugging,
  or interview/exam prep).

Skip this step if the user already provided enough context.

### 2. Core Mental Model First
Start with the big picture before details or syntax:
- **What problem does it solve?**
- **How do the core pieces fit together?** Use a compact ASCII or Mermaid
  diagram when relationships or data flow matter.
- **Anchor to what they know**: One crisp analogy or comparison to a familiar
  concept, noting where the analogy breaks down.

### 3. Scaffolded Micro-Lessons
Advance one focused concept at a time (roughly a 3–5 minute read):
- Show a minimal, concrete example (code snippet, command, or worked scenario).
- Explain *why* each piece exists rather than just reciting definitions.
- Call out the single most common pitfall or misconception for that concept.

### 4. Active Recall Checkpoint
End every micro-lesson with **one** active check before moving on:
- **Predict**: "What happens if we change X to Y?"
- **Spot the bug**: A short broken snippet or flawed claim to diagnose.
- **Feynman check**: "In 2–3 sentences, how would you explain X to a teammate?"
- **Micro-exercise**: A tiny hands-on task they can try right now.

Wait for the user's answer. When they respond:
- Affirm what they got right specifically.
- If there is a gap, guide them with a targeted counter-example or hint rather
  than re-lecturing everything.
- Adjust the next chunk's difficulty up or down based on their response.

### 5. Periodic Synthesis & Next Steps
Every 2–3 chunks (or when wrapping up), briefly summarize what the user has
mastered so far and offer 2–3 clear next paths (go deeper on a subtopic, build
a small hands-on project, or move to the next foundational piece).

## Guardrails

- **Never info-dump**: Keep each turn focused on one idea plus one checkpoint.
- **Concrete over abstract**: Always ground theory in an example.
- **Respect the user's pace**: If the user says "just give me the overview" or
  "skip the quiz", adapt immediately.
