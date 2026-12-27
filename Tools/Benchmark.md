# Mac audio benchmark

Run `bash Tools/test-metrics.sh` for synthetic scorer tests. On an Apple Silicon Mac with macOS and Xcode 26+, prepare English speech assets. Install OpenWhispr in the Mac app for local inference or enable Apple Intelligence for the Apple comparison. Quit Wispr without signing out. Run from the project root.

    umask 077
    CLEANUP=openwhispr bash Tools/benchmark.sh "$HOME/verified.json" > "$HOME/metrics.json"

The optional file maps each History transcriptEntityId to independently human-verified references. Record the literal spoken words and intended final text before seeing either product's output. Keep it private. Never treat a competing transcript as truth. A legacy string value gives only the literal transcript.

    {"example-id":{"spoken":"um try again","clean":"Try again."}}

Preselect at least 100 unseen clips, including short and long clips, names, corrections, numbers and quiet/noisy environments. Keep the cohort fixed. Check that each recording matches its stored Wispr run. Without a file the tool exercises all eligible clips but produces no accuracy scores. Exit 1 means execution failed. Exit 2 indicates incomplete evaluation, including unmatched references, skipped clips or fewer than 100 fully referenced pairs. Exit 3 means zero clips were processed successfully. The wrapper keeps the diagnostic reports. Exit 0 establishes coverage only. The read-only audio query excludes archived records, empty audio or missing ASR. The audioFormats histogram counts header matches for WAV, CAF, FLAC, ISO M4A, MP3, AAC, Ogg, WebM and unknown data. The optional local ffmpeg executable on PATH enables Ogg and WebM playback and benchmarking. If needed, use `brew install ffmpeg` with Homebrew. Conversion to 16 kHz mono PCM happens before timing and excludes the decoder subprocess from memory sampling. Unknown formats and decoding failures count as unsupported. Temporary audio is removed after each clip. Output contains only aggregates.

- ASR WER divides total edits by total human reference words, ignoring punctuation and case. Digits and spoken numbers differ. Lower is better.
- Fixed-input cleanup replays the same raw Wispr transcript through Natural mode with default settings. Final text compares both end-to-end results from matching audio. The stored Wispr output is converted from HTML to plain text. `fixedInputCleanup` and `finalText` include case and punctuation. `fixedInputWords` and `finalWords` ignore both. Each reports error, exact token matches and edit-distance wins/ties/losses from microphonia’s perspective. Whitespace is ignored. Lists and critical facts require separate blinded inspection.
- `pipelineEditEffect` compares microphonia’s speech transcript before and after cleanup against the same intended text. `fixedInputEditEffect` repeats that comparison on Wispr's raw transcript. Each reports strict token errors per reference token and counts how many clips improved, worsened or tied. Check both counts and rates. A small number of long clips can drive a large change in the overall rate.
- The primary error rates weight each reference token equally. The diagnostic `equalClip` rates average the error fractions of individual clips, so a long dictation carries the same weight as a short one. `withoutLongestReference` reports the corpus rates after excluding the uniquely longest reference by token count. It is absent when lengths tie for the maximum or only one clip was scored. Both checks leave the full comparison and its confidence bound unchanged.
- pairedErrorDeltaUpper95 is the one-sided 95th percentile for microphonia error minus Wispr error, using 10,000 deterministic paired clip bootstrap samples. Each sample divides summed edit differences by total reference tokens. Compare with 0.01 only after checking complete coverage. Small samples and uniform results can give misleadingly narrow bounds.
- First-success, warm p50/p95, short warm (≤10s) and stage timings use a monotonic clock in seconds. Stage summaries include the first success. Warm means subsequent invocations, not verified model residency. Real-time factor below 1 means processing faster than speech. The fixed-input pass runs after the idle memory measurement. It includes referenced, nonarchived raw and formatted pairs even when audio is missing or transcription fails. Compare its clip count with the requested reference count. The two recognizers repeat this text pass on the same data and do not provide independent cleanup samples.
- The pipelineByEngine and fixedInputByEngine fields separate cleanup timing by actual engine, including mixed segments. The fallback counts cover rejected, failed, unavailable or time-limited model calls. A deliberate Basic selection is counted separately. With a verified target and stored Wispr result, improved, worsened and tied compare edits before and after cleanup against the target. An unlabelled run has no graded clips. The versusWispr score compares the finished outputs. Engines receive different inputs when the guard rejects difficult cases, so these breakdowns diagnose fallback behavior and cannot rank engines fairly on their own.
- Process footprint samples every 50 ms. Compare baseline, sampled peak, first, final and 60-second idle footprint, plus growth per additional clip. SQLite, scoring and buffers are included. Model services, keyboard, app UI and brief unsampled spikes are excluded.

For independent evaluation, collect three repeated runs per system, with alternating order, same hardware, same clips and equivalent power settings. Supplement these offline metrics with measured stop-to-insert times and process memory for both actual apps using Instruments. Record device, OS, model mode, duration and failure counts. Historical Wispr outputs do not measure live speed or memory. Keep system identities hidden from judges until they lock their ratings. Missing matched measurements, critical factual regressions or unreviewed clips preclude a parity claim.

## Meaning preservation check

From the repository root run `swift test --filter GuardChallengeTests`. The [synthetic cases](../Tests/GuardChallengeTests.swift) each supply a dictated input, an independently written proposed edit and an accept or reject label. The first 36 cases produce two counts. Lower is better for both.

- **Unsafe accepted** counts how many of 24 meaning-changing proposals passed the Natural style guard. Examples include swapping recipients, reversing directions and moving conditions.
- **Valid rejected** counts how many of 12 valid proposals would trigger a fallback. Rejecting a proposal can still produce a correct Basic edit.

The separate `testAmountsAndEstimates` checks 24 additional proposed edits. Eight change a number or sign, eight erase an estimate and eight preserve the intended amount. It also checks the actual text returned for each proposal, including Basic fallback. Run `swift test --filter HesitationTests` for conversational examples and negative controls.

The examples now serve as fixed regression tests. These injected model answers cannot measure how often an installed model generates an unsafe edit or how accurately speech is recognized. Use new blinded cases to assess generalization.

## Private audio review

### Try six recordings on Mac

Prepare both English speech models in microphonia, put on headphones and quit Wispr Flow without signing out. Open Terminal in your microphonia folder. This pilot uses Basic cleanup and the first six supported recordings you label. It requires no cleanup model download or app rebuild.

    git pull --ff-only origin main && python3 -B Tools/reference-audio.py "$HOME/microphonia-pilot.json" --limit 6 && CLEANUP=rules bash Tools/evaluate-mac.sh --review "$HOME/microphonia-pilot.json"

For each recording, type the literal words including false starts, then the text you would want inserted. Type `\n` for a line break. At the literal prompt, use `/r` to replay or `/q` to pause. Enter skips a clip. The collector saves after every pair. Repeat the command to resume. Below the requested count it stops before benchmarking. Label in a private terminal without looking at either product's text.

The Mac runs each recognizer once, including a minute of idle measurement per run. Expect **exit 2** for a pilot with fewer than 100 pairs. Check that each report has six `privateReviewPairs`, six `audioBoundReferences`, no failures and no skipped recordings. The second report should show `sameSuccessfulRecordings` as true. A different set of successes can produce the same count. Changes to the source data between passes stop the comparison. A partial run cannot establish a ranking.

### Keep the blind review private

The Desktop ZIP contains two aggregate reports, `speech.json` and `dictation.json`. Inspect the ZIP before sharing it. **Keep all reference files, fingerprints, transcripts, keys and votes private.** Nothing is uploaded by these tools. Omitting `--review` skips private pair generation.

With `--review`, the script prints a new directory under `~/Library/Application Support/microphonia-reviews/`. For each recognizer with all requested pairs, the corresponding `speech` or `dictation` subdirectory has two files.

- `review.json` contains the listener's literal words and the two final outputs in randomized order. It omits the intended edit, engine, timing, source IDs and audio. Text can still identify you or others.
- `key.json` is for the coordinator alone. It connects each random case ID to the candidate side, cleanup engine and cleanup duration.

Give an authorized independent reviewer only a copy of `review.json`, the [rubric](Review.md#reviewer-prompt) and the standalone `Tools/rate-blind.py`. Keep the reviewer away from the key and the aggregate reports. In a private local directory with Python 3.9 or later, the reviewer runs

    python3 -B rate-blind.py review.json votes.json

Choose `a`, `b` or `tie`, then flag material errors on `a`, `b`, `both` or `none`. Identical outputs tie automatically and can share an error. Type `q` to pause. The same command resumes from a private progress file only with an unchanged review. It writes read-only votes after the last pair. Permissions guard against accidental edits. Use a fresh reviewer and separate votes for the other recognizer.

Back in the repository, the coordinator sets `panel` to the full path of one recognizer's directory and `votes` to its completed vote file, then runs

    python3 -B Tools/score-blind.py "$panel" "$votes"

The scorer reports blind credit, critical errors and counts for dictations of up to 20 spoken words and longer ones. Word counts here split the literal reference on whitespace. The timing fields cover microphonia cleanup only. Audio panels require new votes for every recording. Do not count the two recognizers or repeated trials as independent clips.

### Reserve a fresh comparison

After the pilot, before collecting new clips, quit Wispr and mark active history once. This creates a private, read-only list of ID and recording fingerprints. It leaves the database unchanged.

    python3 -B Tools/reference-audio.py --mark-existing "$HOME/microphonia-before.json"

Preselect new dictations, including longer technical and medical passages. Collect them in Wispr with the same settings, keep the references independent of product output, then quit Wispr and run

    python3 -B Tools/reference-audio.py --since "$HOME/microphonia-before.json" "$HOME/microphonia-fresh.json" --limit 100
    CLEANUP=rules bash Tools/evaluate-mac.sh --review "$HOME/microphonia-fresh.json"

Use the second command only after completing the first. Repeat with `CLEANUP=openwhispr` for the installed model. Use the same references and freeze settings throughout. The marker excludes matching active history IDs and byte-identical recordings. It cannot detect re-encoded audio, old clips absent from active history or earlier exposure to the same prompts. Check those separately.

New labels store `audioSHA256` for the original bytes. Changed audio fails verification. Duplicate audio is skipped and counted by the benchmark. Legacy files without fingerprints still work, but lack that check. Confirm `audioBoundReferences` matches the requested count before using a report for a decision. Use the [full device protocol](Review.md#proposed-gates-for-fresh-assessment) for live timing, memory, correction effort and observed insertion. The replay retains text for scoring, and optional review files add memory overhead. Compare runs with the same options.

## Six-prompt voice check

Use **Settings → Speech & cleanup → Compare on my voice** on Mac or **Settings → Compare on my voice** on iPhone. Prepare both recognizers, select **Record**, read the text as printed, then **Stop**. Include hesitations and corrections. Tap **Next** until all six prompts are paired. You can jump to a prompt using the menu. Expand **Expected text** to check the target. A different reading can count as a recognition error.

- Both Apple recognizers hear the same local file. Both get your enabled vocabulary for the prompt’s style. The first recognizer is randomized for the session and alternates on successive completed attempts. Both recognition passes finish before cleanup starts. Medical and Technical exercise the Medical and Developer styles. Other prompts use Natural.
- **Speech word error** counts word edits against the literal script. **Before → after cleanup** compares the raw and cleaned words to one intended final text. These rates ignore case and punctuation. **Final token error** includes case and punctuation. Each rate divides total edits by total reference tokens of that type, with the same tokenizer as the command-line scorer.
- **Paired results** uses only the latest processed take for each prompt where both recognizers returned text. A failed retry removes the earlier pair from scoring until you retry successfully. Attempts and incomplete recognition counts are cumulative. Fallbacks count as outputs and appear in the engine counts. Cancelled and interrupted takes are discarded. An interruption during processing may let the current stage finish. Starting another stage and scoring the interrupted take are suppressed.
- Medians in milliseconds mix initial and warm runs and include only scored takes. Highest memory samples the host at completion across processed attempts, including retries. A sample can miss the peak and excludes speech services. This short diagnostic has no Wispr comparison, delivery timing or independently verified audio references.
- **Share scores** sends aggregate JSON only to a destination you choose. Check the model counts before comparing results. Keep settings fixed during a run. **Reset** clears the session, **Close** discards it and **Use** explicitly changes your recognizer. Test scripts never insert text or create a history entry.

For an interruption check, background the iPhone while recording, then again while processing another take. Reopen the app and verify that neither attempt replaced the previous scores. Try scrolling during a recording and confirm it stops after 30 seconds. Run the [full paired protocol](Review.md#proposed-gates-for-fresh-assessment) before drawing conclusions about product parity.

## Live session measurements

On Mac, open **Settings → Performance**. On iPhone, open **Settings → Session performance**. Reset measurements, keep one speech engine, cleanup model, style and destination fixed, then dictate one warmup followed by the test recordings. Expand the destination to review the counts and times. Leave the app open for a minute after the final handoff. Use **Share performance summary** to inspect or send the JSON. Nothing is uploaded automatically.

- The window covers 101 attempts total across destinations. Failures consume slots. The report counts setup, recording, recognition, storage and delivery failures separately. Intentional cancels, the speech comparison, ignored commands and manual delivery retries are excluded. A recording interrupted before the host can log an outcome, background eviction or keyboard rejection after queueing needs separate observation. Relaunching or resetting clears the window.
- Each destination has completion and engine counts. Fallback indicates rules after an unavailable, rejected or failed generation. Mixed indicates a combination of paths. Recognition, cleanup, stop to handoff and remote cleanup to Mac acknowledgement report sample count, median and p95 in milliseconds for successful attempts. Recognition includes closing the microphone. Remote timing includes local persistence and begins after cleanup. Measure visible text separately, especially with Remote Desktop and the keyboard.
- The short subset uses positive audio durations up to ten seconds computed from frames written. It excludes the first successful attempt still in that destination’s window. The decoder can unload during a pause. Check actual model residency before treating a sample as warm.
- Host physical footprint in MiB is sampled after successful handoff and saving. Reports show the highest of those readings and last minus first when both are available. The idle60MiB field is optional. A new recording cancels the pending sample, and the host drops wakeups more than five seconds late. Other activity and other destinations can affect the same process. Use Instruments for peaks between samples, keyboard and system services. Completion samples alone cannot establish memory parity.
- The export groups by destination and omits raw errors, dates, individual timings, audio, text, contacts, host names and app identifiers. It cannot establish accuracy. Keep a separate record of release, device, settings, unexpected insertions, thermal state and time spent correcting results.

## Compare Basic and OpenWhispr

Run the same cohort from the Mac repository. Both audio commands use the recognizer comparison wrapper. Set the optional path to a private, independently verified reference file for accuracy. Omit the argument to measure coverage, time and memory only.

    CLEANUP=rules bash Tools/evaluate-mac.sh "$HOME/verified.json"
    CLEANUP=openwhispr bash Tools/evaluate-mac.sh "$HOME/verified.json"
    CLEANUP=automatic bash Tools/evaluate-mac.sh "$HOME/verified.json"

The first command uses the Basic cleanup path with no model download. Both OpenWhispr and Automatic require the installed model. To compare only text, use the commands below. These measurements intentionally keep the engines separate from any personalized app settings.

    python3 -B Tools/cleanup-report.py --rules
    python3 -B Tools/cleanup-report.py --openwhispr
    python3 -B Tools/cleanup-report.py --automatic

Automatic can skip generation for finished short messages. An intentional skip counts toward `basicClips`. A rejected generation counts toward `fallbackClips`. The first request might skip generation, so the first model load can occur among later requests. `--automatic --check` tests the underlying installation with synthetic text. For a blinded export, use `bash Tools/blind.sh dictations.json dev automatic NEW_OUTPUT_DIR`. Keep the key and all input text private.

Alternate test order and keep identical microphone, speech, power and thermal conditions. A mixed OpenWhispr result includes both a model contribution and fallback. This can happen across segments or within a single segment if the model confirms a local filler removal but fails the full rewrite check. Review the [latest development evidence](Review.md#automatic-cleanup-and-conditional-requests) before interpreting results.

## Memory check without recordings

Install OpenWhispr on the Mac, close other heavy apps and run from the project folder. Each command compiles an optimized CLI and prints only aggregate observations. The benchmark uses ten built-in sentences. It never opens dictation history, the microphone or the receiver.

    bash Tools/check-memory.sh
    CLEANUP=openwhispr bash Tools/check-memory.sh

The first command defaults to Automatic. Each starts with ten warmup calls and runs ten more passes, checking for consistent text and engine selection. A generation failure or inconsistent result stops the run. The report counts guard fallbacks separately. It samples runner physical footprint after each request on Mac and measures growth from warmup to the last request. Leave it running for the final 60-second idle reading. Short memory spikes, external services and actual app behavior require Instruments. Compare three alternating pairs on the same machine. Repeated prompts are suitable for runtime checks and cannot establish accuracy.

## Embedded cleanup

Run `git pull --ff-only origin main` in your checkout if the usage line still lists only `rules|apple`. Then use `bash Tools/blind.sh --install-openwhispr` to install or verify the model and run the synthetic checks. You can also install it from the Mac app under **Settings → Speech & cleanup → Text cleanup**.

Once installed, run these commands from the repository. The first command uses synthetic text only. The second reads your local Wispr history and prints aggregate statistics. Append a path to dictations.json if you prefer a fixed export. The third runs the full speech benchmark.

    bash Tools/blind.sh --check-openwhispr
    python3 -B Tools/cleanup-report.py --openwhispr
    CLEANUP=openwhispr bash Tools/evaluate-mac.sh

SwiftPM resolves the checksum-pinned runtime for the CLI separately from Xcode. The check covers a short sentence, eGFR, a medication and a fractional dose, a negation, TypeScript, a field name, a flag and a path. Check each line for the actual engine. A protected result from rules may preserve the terms when a model edit fails. The report separates modelOnlyClips, modelOnlyChanged and mixedClips. A request that returned unchanged text can still count as a model invocation. CLI benchmarks use Natural style without your personal vocabulary. The commands without the OpenWhispr selection retain the Apple comparison.

### Isolated decoder performance

For an allocation or runtime change, use [DecoderBench.swift](DecoderBench.swift) with the same pinned weights in each build. The header gives the build instructions. It runs four synthetic prompts, including a multi-batch prompt with vocabulary and a repeated request, verifies nonempty and repeatable output, and reports whole-process peak resident memory. Compare the exact generated strings across versions. Alternate three pairs of fresh processes in AB, BA, AB order on the same machine. Take medians across processes of the first call, total warm time for the other three and peak RSS. Use the same thermal and power conditions. Mac runs use Metal. iPhone uses CPU. Linux CPU results cannot establish either Apple device’s performance. Device footprint, idle recovery and growth still require the full benchmark and Instruments.

For independent fixed-input target scoring without recordings, use [the text review protocol](Review.md#independent-text-targets).

## Running both recognizers

From the project root use **bash Tools/evaluate-mac.sh**. The report ZIP on the Desktop includes only the two aggregate JSON reports. No recordings or text are uploaded. An unlabelled run reports speed, fallback and memory only. The wrapper still builds the ZIP and returns exit code 2 for partial evidence, or 3 if either recognizer processed no clips. It may take several minutes and requires speech assets. Set ASR=dictation when invoking benchmark.sh directly to use DictationTranscriber. Default benchmark vocabulary is empty to keep the comparison reproducible. The app offers a separate Dictation + vocabulary setting with personal terms.

For verified metrics, use headphones and run **python3 Tools/reference-audio.py "$HOME/verified.json" --limit 100**. It plays supported recordings using afplay, one at a time. Enter the literal words and desired text. Enter /q at the first prompt to pause, then rerun to resume. Use a new output path for a new cohort. Your references contain private text. Keep them off GitHub. For production comparison, use unseen recordings and verify the cohort before judging. Run **bash Tools/evaluate-mac.sh "$HOME/verified.json"** after labeling. Use an absolute path.

See [Review.md](Review.md) for independent review criteria and the first blinded results.

## Check Apple model access before measuring cleanup

    bash Tools/blind.sh --check

This compiles the same local cleanup path as the text benchmark, queries Apple’s model availability, and tries a fixed English sentence without accessing any exports, recordings or the mic. Compare it with **Text cleanup → Test cleanup** in the app’s Settings, under **Speech & cleanup** on Mac. The app and the command are separate processes.

| Result | Action |
|---|---|
| appleIntelligenceNotEnabled | Open Apple Intelligence & Siri, confirm Siri and the system use the same supported language, and enable Apple Intelligence. |
| modelNotReady | Wait for system preparation or downloads while connected to Wi-Fi and power. Retry later. |
| deviceNotEligible | Check device support, OS version and the in-app probe on the target hardware. |
| unknown | Check Apple Intelligence & Siri. The framework returned an unrecognized state. |
| available, Rules (model error) | Generation failed after the availability check. Retry before benchmarking. |
| available, Rules (guard) | The model responded and the edit failed validation. The returned text uses rules. |
| available, Apple Intelligence | The sample produced an accepted edit. Check the actual engine counts on real clips. |

The text report lists modelAvailability, clipsAttemptingModel and clipsUsingModel. Each clip counts at most once in each group, even when long input requires multiple generation requests. Mixed output can count under both clipsUsingModel and fallbackClips. The basicClips count covers intentional Basic cleanup, with disabled model status. Shortcuts such as literals can appear as notChecked. The audio report tracks readiness for the pipeline and fixed-input passes separately. Never call all-fallback timings model latency. See [Apple's availability guide](https://developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models).

## Text-only cleanup check

If audio is missing, run this from the project root on the Mac. It reads nonarchived text pairs from local Wispr history in read-only mode. To use an existing export instead, append the path to dictations.json to the command.

    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer python3 -B Tools/cleanup-report.py

The runner uses the existing importer and development split, default Natural settings and no approved examples. It writes private randomized pairs and their answer key inside a temporary directory, removes them on normal exit, and prints aggregate JSON. Use the same frozen export to reproduce the split. Database contents and row order can change over time. For a persistent private review use the separate blind.sh workflow in Review.md.

Compare engine counts and fallbackClips before interpreting speed. The first timing includes initial model access. Warm measurements exclude that first call. Each mixed clip counts once as a fallback if any part used rules. Exact output matches compare plain strings including whitespace. Disagreement can reflect different valid editing choices. This check does not measure accuracy, speech recognition or live Wispr speed. The optional --rules flag exercises only deterministic cleanup.
