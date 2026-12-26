# Interactive smoke test

This is a manual procedure, not evidence that a real Maki session passed.
Run it in a disposable product workspace with the plugin installed and
enabled; record the Maki version and exact package revision.

1. Open `/agent` with no custom definitions. Record the displayed paths and
   statuses in the separate help section. The built-in default must remain
   available without a search box, counts, model or persona details. Resize
   the terminal and scroll with Up/Down or Home/End to read every path;
   long paths must wrap without truncation.
2. In the shared global directory (`~/.agents/agents/`) shown by the picker,
   create a file named
   `smoke-researcher.md` containing the following definition:

   ```markdown
   ---
   name: smoke-researcher
   description: Temporary persona validation
   ---

   On the first user request, reply with the exact phrase
   SMOKE-RESEARCHER-READY before any other text.
   ```

3. Reopen `/agent` (no reload should be necessary). Search for
   `SMOKE`, select the matching agent and confirm that a new session opens.
   Wait for the activation notification and check the agent status segment.
   Send a neutral prompt such as "Introduce yourself." Record the actual
   reply and inspect the native session prompt/telemetry where available.
4. Save the session by completing a turn, then close and reopen Maki.
   Resume the session using Maki's native session selector. Confirm the
   agent status and persona remain active. Rename the temporary source file
   before resuming to check the persisted snapshot rather than discovery.
5. Start `/agent default` and send the same neutral prompt. Verify the
   temporary persona is absent. Confirm the original session still exists.
6. Restore the temporary definition if renamed. In a disposable Maki config,
   ensure there is no pre-existing `agent-models.json` or preview YAML (if
   present, back up before proceeding). Record the active session and its
   model/effort. Open the native model picker, note an available model with
   reasoning support and cancel without switching. Open `/agent`, highlight
   `smoke-researcher`, press Tab, search for that model, select it and choose
   a supported effort. Confirm the effective preferences appear on return,
   and the original session/model/effort did not change. Check the saved
   JSON contains exactly the selected model and thinking for this agent.
7. Close and reopen Maki; verify the profile is still displayed and start
   `/agent smoke-researcher`. Record the native model and effective effort
   before sending a message. Reopen the editor, choose another model or
   effort and cancel before saving; verify the file and profile are unchanged.
   Select "Reset to agent defaults" and verify that the profile is removed
   and inherited values return. If no suitable model is available, mark the
   model/effort check BLOCKED, not PASS.
8. In the disposable config only, back up the valid JSON file and replace
   its contents with each fixture in turn: `[]`, `{"smoke-researcher":[]}`,
   `{"smoke-researcher":{"model":null}}`,
   `{"smoke-researcher":{"thinking":null}}`, an empty file, and malformed
   JSON. For each, `/agent` and `/agent smoke-researcher` must report an
   invalid-preferences error without starting a custom session or replacing
   the file; `/agent default` must still work. Restore the valid file, then
   verify `{}` and `{"smoke-researcher":{}}` are valid mappings.
9. Partial selection: create a second temporary definition or use the existing
   `smoke-researcher` and a name that shares its prefix, then run `/agent
   smoke-r`. A unique partial opens that agent directly; `/agent smoke` opens the
   pre-filtered picker with ranked matches and creates no session; `/agent zzz`
   flashes Unknown. With invalid preferences as in step 8, `/agent smoke-r`
   reports the preferences error while `/agent default` still works.
10. Inline suggestions: type `/agent ` in a blank draft and confirm dimmed
    candidate names appear at end of line and change as you type; for a unique
    prefix confirm inline ghost suffix followed by `· → to autocomplete`; for a
    substring-only unique match confirm the dimmed `→ name · → to autocomplete`
    hint (the key hint is omitted when it does not fit). Lists of several
    candidates show no key hint. With a single suggestion press Right: the query
    becomes the full agent name and the marks disappear; Enter then opens it.
    With several or no suggestions, Right behaves natively. Confirm typing ordinary text never shows marks and
    that native `/` command completion still works. Type `/agent foo` then more
    arguments and press Enter; multi-tab changes keep independent state. Revoke
    `session_read` and confirm only suggestions disappear. With many agents,
    confirm typing remains responsive and no filesystem scan runs per key.
11. Repeat-agent shortcut: in a disposable config without `agent-settings.json`,
    press Ctrl+n (`<C-n>`) with an empty and with a non-empty draft of a session
    started with `smoke-researcher`; a new session with the same agent and
    status opens each time. In a native session the same chord opens the agent
    picker. Use two panes with different agents to confirm each repeats its
    own. Then open `/agent`, press Shift+Tab and confirm the Settings screen is
    organized into sections, rows with values, a description area and a
    separate status area. Press Enter to disable the shortcut; confirm the
    binding disappears and `agent-settings.json` contains
    `{"repeat_agent": false}`. Press Enter again to enable it; confirm the
    binding applies immediately and the file is `{}`. Disable it again and run
    `/agent-new`; it must still open a new session for the focused agent.
    Confirm picker query and selection survive returning with Escape, and that
    `agent-models.json` is unchanged. If another binding already holds Ctrl+n,
    confirm the existing binding still works and Settings reports the conflict
    with the owner.
12. Restore the original preference file if backed up, or remove only the
   temporary preference and `agent-settings.json` files created for this test.
   Delete the temporary test definition. Do not remove unrelated configuration
   or session data.

Record actual results for discovery, activation, isolation, resume,
filtering, cancellation, compact sizing, model/effort selection, persistence,
reset and malformed preference rejection as PASS, FAIL or BLOCKED.
A model repeating the marker alone is not proof of system-prompt placement;
inspect available native evidence as well. If the definition is missing,
check the listed directory, file extension, Maki log and filesystem grants.
