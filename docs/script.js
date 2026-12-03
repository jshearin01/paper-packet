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

  /* ---------- Lifecycle stepper ---------- */
  var LOOP_STEPS = [
    {
      title: "1 · Build — on the PC, from a confirmed scope",
      body: "The PC companion assembles the packet from an item list the user has confirmed — nothing is built on an assumed scope. Documents become PDFs, page images, and text extracts, and the manifest records a SHA-256 for every file.",
      meta: [
        "Capped at 100 pages and 50 MB, counting everything delivered",
        "Item 0 carries the previous block's notes, verbatim",
        "A single packet_bundle.zip is written for verified import"
      ]
    },
    {
      title: "2 · Sync — OneDrive, verified both ways",
      body: "In the Work profile, packets move through OneDrive: the PC writes to the TabletPacket/Out folder and the app imports through Android's Storage Access Framework, with checksum verification before anything is imported. A Downloads import/export fallback covers tablets where OneDrive does not appear in the system file picker.",
      meta: [
        "Bundle bytes verified against the manifest before unzipping",
        "Failed imports delete the staging copy and import nothing",
        "Works without Zscaler — OneDrive on the tablet does not need the VPN"
      ]
    },
    {
      title: "3 · Read & annotate — offline, on the tablet",
      body: "The reader shows pre-rendered page images, so page turns stay fast on modest hardware. Notes can be anchored to a specific sentence, written in pen, typed, or spoken. Voice notes are transcribed on the tablet — the audio itself never leaves the device.",
      meta: [
        "Pen, typed, and voice notes; handwriting-to-text on the stylus pad",
        "Quick Note for thoughts that arrive away from a packet",
        "Meeting Mode for live capture with page and star markers"
      ]
    },
    {
      title: "4 · Return — text only, filed verbatim",
      body: "Finished work is assembled in the Outbox as text-only return packages — transcripts and typed notes, never audio — and sent back to the PC's TabletPacket/In folder. The PC companion files complete packages, presents them verbatim, and rejects any package containing audio.",
      meta: [
        "Complete only when every listed file is present with stable size",
        "Incomplete packages contribute IDs and missing-file status only — never partial text",
        "Unconfirmed proposals carry forward, labelled, until resolved"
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

  /* ---------- Anatomy tabs ---------- */
  var anatTabs = document.querySelectorAll(".anat-tab");
  var panels = { pc: document.getElementById("anat-pc"), tablet: document.getElementById("anat-tablet") };
  anatTabs.forEach(function (btn) {
    btn.addEventListener("click", function () {
      var key = btn.getAttribute("data-tab");
      anatTabs.forEach(function (b) {
        var active = b === btn;
        b.classList.toggle("is-active", active);
        b.setAttribute("aria-pressed", active ? "true" : "false");
      });
      Object.keys(panels).forEach(function (k) {
        if (panels[k]) panels[k].hidden = k !== key;
      });
    });
  });
})();
