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
6. Delete the temporary test definition (or restore a renamed file before
   removing it). Do not remove any unrelated configuration or session data.

Record actual results for discovery, activation, isolation, resume,
filtering, cancellation and compact sizing as PASS, FAIL or BLOCKED.
A model repeating the marker alone is not proof of system-prompt placement;
inspect available native evidence as well. If the definition is missing,
check the listed directory, file extension, Maki log and filesystem grants.
