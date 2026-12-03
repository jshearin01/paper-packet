/* Packet site interactions — vanilla JS, no dependencies. */
(function () {
  "use strict";

  /* Marks JS as running so .reveal content is hidden only when the
     reveal script is present; without JS everything stays visible. */
  document.documentElement.classList.add("js");

  /* ---------- Mobile nav ---------- */
  var navToggle = document.getElementById("navToggle");
  var navLinks = document.getElementById("navLinks");
  if (navToggle && navLinks) {
    navToggle.addEventListener("click", function () {
      var open = navLinks.classList.toggle("open");
      navToggle.setAttribute("aria-expanded", open ? "true" : "false");
    });
    navLinks.addEventListener("click", function (e) {
      if (e.target.closest("a")) {
        navLinks.classList.remove("open");
        navToggle.setAttribute("aria-expanded", "false");
      }
    });
  }

  /* ---------- Scroll reveal ---------- */
  var revealEls = document.querySelectorAll(".reveal");
  if ("IntersectionObserver" in window && revealEls.length) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) {
          entry.target.classList.add("in");
          io.unobserve(entry.target);
        }
      });
    }, { threshold: 0.12 });
    revealEls.forEach(function (el) { io.observe(el); });
  } else {
    revealEls.forEach(function (el) { el.classList.add("in"); });
  }

  /* ---------- Day stepper ---------- */
  var LOOP_STEPS = [
    {
      title: "1 · Morning batch — 08:30, about 20 minutes",
      body: "Start with the day's top three from memory, on a blank page, before opening any device. Then one short PC batch: any late returns are filed and shown verbatim, today's packet is confirmed — never built on an assumed scope — and synced to the tablet. Airplane mode on. Laptop closed.",
      meta: [
        "Returns presented verbatim; only tasks you confirm are acted on",
        "The packet is confirmed with you before anything is built",
        "The tablet is verified on the tablet before the laptop closes"
      ]
    },
    {
      title: "2 · Morning block — offline, on the tablet",
      body: "Read, annotate, and record voice notes attached to the item — and the exact sentence — they belong to. The transcription queue runs in the background on the tablet while you keep working. A question that occurs mid-block goes in the packet margins or becomes a \u201CQuestion:\u201D voice note, not a reason to open the laptop.",
      meta: [
        "Pen, typed, and voice notes; handwriting-to-text on the stylus pad",
        "Close items with a one-sentence decision note",
        "Quick Notes capture thoughts that arrive away from a packet"
      ]
    },
    {
      title: "3 · Midday batch — 12:30, about 15 minutes",
      body: "Check the transcription queue is empty — notes still transcribing stay on the tablet for the next return, never returned as audio — then sync the return back. It is filed verbatim, and last block's notes become the first item of the next packet, so the thinking continues. Confirm the next packet's scope, build it, sync, airplane mode on, laptop closed.",
      meta: [
        "Last block's notes open the next packet, verbatim",
        "Unconfirmed proposals carry forward, labelled as unconfirmed",
        "A batch that runs long is still one batch: smaller packet, not a fourth batch"
      ]
    },
    {
      title: "4 · Afternoon block — offline, on the tablet",
      body: "The same as the morning: read, annotate, record, close items. Meetings are joined in Teams; Packet's Meeting Mode sits alongside for the agenda and star marks, and debriefs are recorded straight after each meeting.",
      meta: [
        "Outlook and Teams are opened deliberately, not grazed",
        "Meeting debriefs recorded straight after each meeting",
        "Syncs happen plugged in, on 5 GHz, with the charger at the batch desk"
      ]
    },
    {
      title: "5 · Evening batch — 16:30, about 20–30 minutes",
      body: "Sync the return and file it verbatim, as at midday. Then type the final decisions — written by hand or dictated and transcribed on the tablet earlier — into the work systems yourself: re-typing and re-reading are features, not waste. Triage any remaining Quick Notes, and optionally build an evening packet, or leave the returns for tomorrow's first packet.",
      meta: [
        "Outward sends need their own yes on the exact final content",
        "Final decisions typed into work systems by you",
        "Evening packet optional; returns can wait for tomorrow"
      ]
    }
  ];

  var loopSteps = document.querySelectorAll(".loop-step");
  var loopTitle = document.getElementById("loopTitle");
  var loopBody = document.getElementById("loopBody");
  var loopMeta = document.getElementById("loopMeta");

  function renderLoopStep(index) {
    var step = LOOP_STEPS[index];
    if (!step || !loopTitle) return;
    loopTitle.textContent = step.title;
    loopBody.textContent = step.body;
    loopMeta.innerHTML = "";
    step.meta.forEach(function (item) {
      var li = document.createElement("li");
      li.textContent = item;
      loopMeta.appendChild(li);
    });
    loopSteps.forEach(function (btn, i) {
      var active = i === index;
      btn.classList.toggle("is-active", active);
      btn.setAttribute("aria-pressed", active ? "true" : "false");
    });
  }

  if (loopSteps.length) {
    loopSteps.forEach(function (btn) {
      btn.addEventListener("click", function () {
        renderLoopStep(parseInt(btn.getAttribute("data-step"), 10));
      });
    });
    renderLoopStep(0);
  }

  /* ---------- Reader demo ---------- */
  var sentences = document.querySelectorAll(".sent");
  var anchorChip = document.getElementById("anchorChip");
  var noteText = document.getElementById("noteText");
  var saveNote = document.getElementById("saveNote");
  var noteHint = document.getElementById("noteHint");
  var notesList = document.getElementById("notesList");
  var noteCount = document.getElementById("noteCount");
  var simulateReturn = document.getElementById("simulateReturn");
  var packagePreview = document.getElementById("packagePreview");
  var packageBody = document.getElementById("packageBody");

  var anchored = null; // { n: string, text: string }
  var noteType = "typed";
  var notes = [];

  function sentenceText(btn) {
    return btn.textContent.replace(/\s+/g, " ").trim();
  }

  function setAnchor(btn) {
    sentences.forEach(function (s) { s.classList.remove("is-anchored"); });
    btn.classList.add("is-anchored");
    anchored = { n: btn.getAttribute("data-n"), text: sentenceText(btn) };
    anchorChip.textContent =
      "Anchored to sentence " + anchored.n + ": \u201C" + anchored.text + "\u201D";
    anchorChip.classList.add("has-anchor");
    if (noteText) noteText.focus();
  }

  sentences.forEach(function (btn) {
    btn.addEventListener("click", function () { setAnchor(btn); });
  });

  document.querySelectorAll(".seg-btn").forEach(function (btn) {
    btn.addEventListener("click", function () {
      document.querySelectorAll(".seg-btn").forEach(function (b) {
        b.classList.remove("is-active");
        b.setAttribute("aria-pressed", "false");
      });
      btn.classList.add("is-active");
      btn.setAttribute("aria-pressed", "true");
      noteType = btn.getAttribute("data-type");
    });
  });

  function renderNotes() {
    if (!notesList) return;
    notesList.innerHTML = "";
    noteCount.textContent = String(notes.length);
    if (!notes.length) {
      var empty = document.createElement("li");
      empty.className = "notes-empty";
      empty.textContent = "No notes yet. Tap a sentence, write a note, attach it.";
      notesList.appendChild(empty);
      return;
    }
    notes.forEach(function (note) {
      var li = document.createElement("li");
      var meta = document.createElement("p");
      meta.className = "note-meta";
      meta.textContent =
        (note.type === "voice" ? "Voice note · transcribed on-device" : "Typed note") +
        " · anchored to sentence " + note.n + " (block p1-b00" + note.n + ")";
      var text = document.createElement("p");
      text.className = "note-text";
      text.textContent = note.text;
      li.appendChild(meta);
      li.appendChild(text);
      notesList.appendChild(li);
    });
  }

  if (saveNote) {
    saveNote.addEventListener("click", function () {
      if (!anchored) {
        noteHint.textContent = "Tap a sentence on the page first — notes anchor to an exact sentence.";
        return;
      }
      var text = noteText.value.replace(/\s+/g, " ").trim();
      if (!text) {
        noteHint.textContent = "Write the note first, then attach it.";
        noteText.focus();
        return;
      }
      notes.push({ n: anchored.n, anchor: anchored.text, text: text, type: noteType });
      noteText.value = "";
      noteHint.textContent = "Attached to sentence " + anchored.n + ". Tap another sentence to anchor the next note.";
      renderNotes();
      if (packagePreview && !packagePreview.hidden) renderPackage();
    });
  }

  function renderPackage() {
    var lines = [];
    lines.push("return-package/  (one folder per note)");
    lines.push("");
    notes.forEach(function (note, i) {
      /* Return folders are stamped from 09:40, one minute apart. */
      var total = 9 * 60 + 40 + i;
      var hh = String(Math.floor(total / 60)).padStart(2, "0");
      var mm = String(total % 60).padStart(2, "0");
      var stamp = "2026-10-21_" + hh + mm;
      lines.push(stamp + "_sample-memo/");
      lines.push("  meta.json          anchor_quote: \"" + note.anchor + "\"");
      lines.push("                     block: p1-b00" + note.n +
        " · transcription: on-device · audio: none");
      lines.push(note.type === "voice"
        ? "  transcript.md      (transcribed text — the recording stays on the tablet)"
        : "  note.md            (typed text)");
      lines.push("");
    });
    lines.push("audio files included: 0  —  the PC rejects any package containing audio.");
    packageBody.textContent = lines.join("\n");
    packagePreview.hidden = false;
  }

  if (simulateReturn) {
    simulateReturn.addEventListener("click", function () {
      if (!notes.length) {
        noteHint.textContent = "Attach at least one note first — the return package is assembled from your notes.";
        return;
      }
      renderPackage();
      packagePreview.scrollIntoView({ behavior: "smooth", block: "nearest" });
    });
  }

  renderNotes();
})();
