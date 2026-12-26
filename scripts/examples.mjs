import { write } from "./stack.mjs";

export async function seed(call) {
  const date = (days = 0) => {
    const day = new Date();
    day.setDate(day.getDate() + days);
    return [
      day.getFullYear(),
      String(day.getMonth() + 1).padStart(2, "0"),
      String(day.getDate()).padStart(2, "0"),
    ].join("-");
  };
  const existing = await call("export_workspace");
  if (existing.projects.length || existing.saved_filters.length) {
    console.log("Local sign-in is ready. Preserved existing records and skipped examples.");
  } else {
    const add = (kind, values, parent) => call("write_record", write(kind, values, { parent }));
    const project = (name, fields) => add("projects", { name, project_date: date(), ...fields });
    const guide = await project("The Field Guide to Small Systems", {
      kind: "Book",
      status: "In Progress",
      categories: ["Publishing"],
      ai_tools: ["Claude"],
      tags: ["Manuscript"],
      target_date: date(-2),
      description: "Short essays on how independent teams design software.",
      next_action: "Proofread the chapter on access patterns.",
      favorite: true,
    });
    for (const [format, state, days] of [
      ["Kindle", "Ready", 3],
      ["Paperback", "Planned", 10],
      ["Hardcover", "Planned", 20],
    ]) {
      await add(
        "releases",
        {
          channel: "Amazon KDP",
          label: "First Edition",
          format,
          state,
          visibility: "Public",
          planned_date: date(days),
        },
        guide,
      );
    }
    await project("Archive Index", {
      kind: "Knowledge Base",
      status: "Planned",
      next_action: "Define tags for the first collection.",
      tags: ["Reference"],
      target_date: date(4),
    });
    const paper = await project("Lightweight Retrieval Study", {
      kind: "Research",
      categories: ["MSc"],
      status: "In Progress",
      ai_tools: ["ChatGPT", "Codex CLI"],
      ides: ["VS Code"],
      stack: ["Python", "PyTorch", "C++"],
      favorite: true,
      priority: "High",
      client: "Graduate Research",
      target_date: date(),
      next_action: "Compare recall across the two baseline models.",
    });
    await add(
      "notes",
      {
        title: "Baseline Review",
        body: "Keep the validation split fixed.\n\n- Recheck tokenization\n- Publish only the sample notebook",
        note_date: date(),
      },
      paper,
    );
    await add(
      "repositories",
      {
        label: "Research",
        url: "https://github.com/example/private-study",
        is_primary: true,
        visibility: "Private",
      },
      paper,
    );
    const repo = await add(
      "repositories",
      { label: "Companion", url: "https://github.com/example/study-notebook", visibility: "Public" },
      paper,
    );
    await add(
      "releases",
      {
        label: "Example Notebook",
        channel: "GitHub",
        state: "Live",
        actual_date: date(-4),
        visibility: "Public",
        repository_id: repo,
      },
      paper,
    );
    await project("City Walks", {
      kind: "Video",
      status: "On Hold",
      next_action: "Choose the next walking route.",
      tags: ["Film"],
    });
    const app = await project("Margin Notes", {
      kind: "Software",
      categories: ["Personal"],
      status: "In Progress",
      favorite: true,
      priority: "High",
      structure: "Monorepo",
      platforms: ["Web", "macOS"],
      ai_tools: ["Codex CLI", "Claude Code"],
      ides: ["VS Code", "Xcode"],
      stack: ["Next.js", "SwiftUI", "Supabase"],
      description: "A reading journal for research papers and long-form essays.",
      tags: ["Reading", "Design"],
      next_action: "Check keyboard navigation in the annotation sidebar.",
      target_date: date(7),
    });
    await add(
      "notes",
      {
        title: "Reading Layout",
        note_date: date(),
        body: "Keep the page width at **72 characters**.\nUse the system font for annotations.\n\n```css\narticle { max-width: 72ch; }\n```",
      },
      app,
    );
    await add(
      "prompt_versions",
      {
        body: "Build a quiet reading journal.\n\nPreserve the original text and author’s spelling.\n",
        summary: "Initial direction",
        tool: "ChatGPT",
      },
      app,
    );
    await add(
      "links",
      {
        label: "Original Brief",
        url: "https://chatgpt.com/c/example",
        kind: "Conversation",
        original: true,
      },
      app,
    );
    await add(
      "repositories",
      {
        label: "Source",
        url: "https://github.com/example/margin-notes",
        default_branch: "main",
        visibility: "Private",
        is_primary: true,
      },
      app,
    );
    await add(
      "releases",
      {
        label: "Web Reader",
        channel: "Vercel",
        visibility: "Public",
        state: "Live",
        actual_date: date(-3),
        url: "https://example.org/reader",
      },
      app,
    );
    await add(
      "releases",
      {
        label: "Mac Preview",
        channel: "App Store",
        format: "macOS",
        visibility: "Unlisted",
        planned_date: date(5),
      },
      app,
    );
    await add("saved_filters", {
      name: "Active Research",
      filters: { kind: ["Research"], status: ["In Progress"] },
    });
    await add("saved_filters", {
      name: "Ready for GitHub",
      filters: { state: ["Ready"], channel: ["GitHub"] },
    });
    console.log("Created local examples.");
  }
}
