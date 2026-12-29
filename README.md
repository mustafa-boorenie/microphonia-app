<img src="Artwork/microphonia.svg" width="90" alt="microphonia waveform logo">

# microphonia.

Dictate a message, write in your scratchpad, or use the iPhone keyboard. No account required. Free, with optional one-time tips under **Settings → support the maker.** on iPhone. Tips do not unlock features.

[Privacy](PRIVACY.md) · [Support](SUPPORT.md) · [Build from source](#run-on-your-devices) · [MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)

Native English, Spanish and Arabic dictation for iPhone and Mac. Targets iOS 26 and macOS 26 with Xcode 26 or newer. Apple SpeechAnalyzer handles speech recognition. OpenWhispr Text Edit (2B on Mac, 0.8B on iPhone) cleans English transcripts on the device without Apple Intelligence, an API key or a subscription. Apple Intelligence and basic cleanup remain selectable. There is no cloud inference fallback.

Choose **auto.** with the globe in **dictation.** on iPhone or in **Settings → Speech and cleanup** on either device, then **prepare offline speech.** Keyboard setup can also prepare the assets. Apple installs any missing speech assets for English, Spanish and Arabic. Availability depends on the device and storage.

The iPhone and Mac apps include the [VoxLingua107 language detector](THIRD_PARTY_NOTICES.md#spoken-language-identification--voxlingua107). It uses the first few seconds of audio on device, without uploading audio or downloading anything from Hugging Face.

Auto selects one language per recording, not per sentence. For very short or ambiguous clips it can reuse the last language in this session. Pin a language instead for predictable results or to install fewer speech assets. Spanish (Spain) and Arabic (Saudi Arabia, Apple Dictation) keep the original text without English cleanup or snippet expansion. Swipe typing remains English.

**Distribution.** The instructions below describe personal builds. The Mac companion is distributed as source. The iOS App Store configuration uses Apple Intelligence when available or Basic, with an optional paired Mac for English cleanup. It does not offer a local OpenWhispr model download or launch the host from the keyboard. Use the **keyboard dictation.** shortcut or start a keyboard microphone session in **dictation.** No personal exports, signing credentials or OpenWhispr weights are bundled.

For the store variant, archive the **microphonia** scheme with `SWIFT_ACTIVE_COMPILATION_CONDITIONS=APP_STORE` for both the host and extension. To exercise tips locally, select `Store/Microphonia.storekit` under the scheme's Run → Options → StoreKit Configuration. Local StoreKit transactions do not charge real money. Production prices and availability come from App Store Connect.

## Update an existing Mac checkout

From the microphonia folder in Terminal, run this once to update the source, install or verify the optional OpenWhispr model and open the project.

    git pull --ff-only origin main && bash Tools/blind.sh --install-openwhispr && open microphonia.xcodeproj

If the usage message lists only `rules|apple`, the script in that folder predates OpenWhispr. Check that the pull completed successfully and `bash Tools/blind.sh --help` lists the install and check flags. Installation uses the same Application Support folder as the Mac app. Running the updated app in Xcode is still required. For local OpenWhispr cleanup on iPhone, download OpenWhispr separately in the personal build.

## Dictation shortcuts

Open **Settings → General** with **⌘,** in microphonia or choose **Dictation shortcuts…** from the waveform menu. The settings search recognizes terms such as “push to talk”, “Right Option” and “Tailscale”.

| Action | Default | How to use it |
|---|---|---|
| Toggle dictation | ⌃⌥Space | Press once to start and once to finish. |
| Hold to talk | ⌃⌥⇧Space | Hold while speaking and release to insert, or double-tap to keep recording and press again. |
| Open scratchpad | ⌃⌥N | Open your recent notes from another app. |

Choose **Quick setup → Hold Right ⌥ to talk** to dictate while holding Right Option. Choose **Press Right ⌥ to toggle** for hands-free dictation. If one dictation action already uses Right Option, **Swap keys** exchanges the hold and toggle shortcuts. Scratchpad keeps its own shortcut. Hover over the bar’s microphone to see the updated hint.

For a different key, click **Change** beside an action and press the new shortcut. If the key already controls the other dictation action, choose **Swap shortcuts** to exchange the two keys. Press Escape or **Keep current shortcuts** to leave both alone. Dictation shortcuts are suspended during this choice. Scratchpad always requires its own change. Use **Test shortcuts** to check both press and release with no recording or insertion. Click **Done** or press Escape, then try dictating into TextEdit. **Quick setup → Reset shortcuts** restores all three defaults. A single modifier is also sent to the foreground app. Disable any competing binding in other dictation apps. Saved dictation shortcuts take precedence if they already use the new Scratchpad default.

## Home, Scratchpad and Insights

- **Home** shows a dismissible setup tip, the active style, recent dictations and a link to your profile. Expand a row to check the original transcript and cleanup engine. Search covers earlier days too. Use the pencil to correct a result.
- **Scratchpad** supports typing, dictating, searching and sorting notes. Select a note to edit or rewrite it, undo the rewrite or save a copy after a sync conflict. On Mac, **Add to bar** controls the note button. The shortcut chip changes the same binding as Settings.
- **Insights** derives a voice profile, word counts, speaking pace, streaks and destination shares from this device’s saved history. On iPhone use the chart icon. Phrase and correction examples stay masked until revealed. They hide again when you leave. A profile reflects usage patterns and selected styles. It does not assess transcription accuracy.
- **Settings → Privacy** on Mac lets you disable storing the receiving app’s name with future successful cursor insertions. This starts enabled. Window titles, URLs and screen contents are excluded. The breakdown counts known destinations only. Phone entries indicate the selected route, including pending sends. Imported examples do not count. Removing a history entry updates Insights independently of any saved note or approved example.

## Switch to OpenWhispr

1. Pull the update and open the Xcode project. Allow Xcode to resolve the pinned llama.cpp dependency. The official binary supports macOS and physical iPhones. Select your connected phone instead of the simulator. Run **MicrophoniaMac** and **microphonia** on their respective devices.
2. On Mac, open **Settings → Speech & cleanup**. On iPhone, open **Settings**. Under **Text cleanup → Engine** choose **OpenWhispr**. Existing installations keep their previous engine until you change it. New installations default to OpenWhispr with basic cleanup until you download the model.
3. Press **Download OpenWhispr** on Wi-Fi (1.3 GB on Mac, 529 MB on iPhone). A Mac that already has the 0.8B model keeps using it until you press **Download the more accurate model**. Keep the app open. Press **Test cleanup** after installation and check for **Sample engine · OpenWhispr**. If loading repeatedly fails, remove the model and download again. The model is separate from offline speech assets.
4. Under **Learn → Vocabulary and snippets** on Mac or **my voice. → dictionary.** on iPhone, choose **Pronunciation**. Set **Apply to** to **Medical**, enter `e g f r` and `eGFR`, then add the term. For **Developer**, try `type script` and `TypeScript`. Use what your recognizer actually hears. Speech recognition also gets the preferred spelling. Repeat on each device.
5. Try “Um, check e g f r before continuing metformin 500 mg daily” in Medical style. Compare the original with the final text, then try a short note with the Mac asleep. To test remote insertion, wake the Mac, focus TextEdit, and dictate from **Send to Mac**. Cleanup on a paired Mac does not require a focused text field; insertion does.

The [OpenWhispr Text Edit v1 model](https://huggingface.co/OpenWhispr/openwhispr-text-edit-0.8b-GGUF) is a dictation fine-tune of Qwen3.5-0.8B; the Mac uses the [2B version](https://huggingface.co/OpenWhispr/openwhispr-text-edit-2b-GGUF). Installation fetches Q4_K_M from Hugging Face and checks its size and SHA-256. Only the download contacts the model host. The model card describes AGPL-3.0 terms. Review the attribution, source and licensing requirements before distribution or offering network access. The [llama.cpp b13714 runtime](https://github.com/ggml-org/llama.cpp/releases/tag/b13714) is [MIT licensed](Packages/LocalLLM/LICENSE-llama.cpp).

Inference runs in the host app with Metal on Mac and CPU on iPhone for background compatibility. The decoder clears context after each request and schedules unloading after 10 idle minutes or under memory pressure on Mac, and after 45 idle seconds on iPhone. A rejected, failed or truncated generation falls back to basic cleanup for that segment. On iOS, a nearly exhausted background window also triggers fallback to leave time for delivery. Suspension can still interrupt the app. The keyboard extension never loads the weights.

## Faster Natural dictation

With OpenWhispr installed, open **Settings → Speech & cleanup → Text cleanup → Natural cleanup** on Mac or **Settings → Text cleanup → Natural cleanup** in the iPhone app. Choose on each device. The iPhone handles Send to Mac, the keyboard and local notes.

- **OpenWhispr** is the default. It uses the model even for short messages.
- **Automatic** skips generation when a single line of up to 20 words and 320 UTF-8 bytes starts with a capital letter, ends with sentence punctuation, passes checks for hesitations and repeats, and Basic would leave it unchanged. For example, “Please bring the blue folder.” can go straight to the cursor. More complex text still uses OpenWhispr.
- **Basic** skips generation for Natural dictation. The old **Use Basic for Natural** setting carries over.

Snippets and inline replacements work in all three modes. When generation is skipped, speech recognition can still use vocabulary hints, but the cleanup model cannot correct a spelling. Natural with custom instructions and other AI styles continue to use OpenWhispr. Verbatim keeps the original text. To skip generation across styles, choose **Basic** under **Engine**.

All three modes handle long requests, interrupted phrases and clearly ordered steps. They keep related questions together and can separate a closing paragraph from a numbered list. Try a short message and a longer task list, then check History or the latest dictation to see which engine ran. A mixed result can mean that OpenWhispr confirmed an isolated filler removal while Basic supplied the rest of the text. See the [development results](Tools/Review.md#automatic-cleanup-and-conditional-requests) and [comparison commands](Tools/Benchmark.md#compare-basic-and-openwhispr).

When a hesitation separates two quantities, the app can leave the wording intact so you can verify the intended number. For a quick check, dictate “We need like an hour to finish the review.” The estimate should remain approximate. When testing clinical or technical dictations, check signs, decimal points and units against what you said. A cleanup check cannot recover a decimal already missed by speech recognition.

## Transcription and cleanup evaluation

The dictation path is record, recognize on the device while you speak, apply the selected cleanup style and deliver text. Quiet or whispered speech is amplified automatically. No computer control or screen recording is needed.

1. **Test your voice.** On Mac, open **Settings → Speech & cleanup**. On iPhone, end any keyboard mic session and open **Settings**. Select **Compare on my voice → Prepare both models**. Tap **Record**, read the prompt including hesitations, then **Stop**. Each take goes through both Apple recognizers and your selected cleanup. Tap **Next** for all six prompts, including medical and technical terms. Open **Paired results** to compare mistakes and timing. Choose **Use** to change recognizers. **Share scores** exports an [aggregate report](Tools/Benchmark.md#six-prompt-voice-check) without text or recordings.
2. **Test cleanup independently.** In the same pane under Text cleanup, select a model and press **Test cleanup** or **Test OpenWhispr**. This uses a built-in sentence, Natural style and no personal examples. The result distinguishes system availability, generation failure and guard rejection. Preparing speech assets does not enable the language model.
3. **Try real dictation.** On Mac, expand a recent dictation on Home. On iPhone, look at Latest dictation in Dictate to see which engine ran this session. Compare the original and cleaned text. On Mac, if there is no text field to type into, or the insertion point changes after recording starts, a box above the bar shows the finished text until you copy it, close it or dictate again. Only **Copy** writes to the clipboard. History retains the text.
4. **Measure delivery.** Reset **Settings → Performance** on Mac or **Settings → Session performance** in the iPhone app. Test one destination at a time. Expand **Send to Mac** on the phone for recognition time, cleanup time and cleanup to Mac acknowledgement. After a minute of inactivity, use **Share performance summary** for a [local aggregate report](Tools/Benchmark.md#live-session-measurements). It contains no transcripts or recordings.

Each test recording stops after 30 seconds. Audio is removed after recognition or cancellation. Closing the sheet discards transcripts and scores. Test output stays out of History, Scratchpad, the keyboard and delivery queues. Check this by closing a recording mid-sentence, then verifying History and starting a normal dictation. When using a new build also test an initially unavailable model and a changed insertion target in TextEdit.

Run `bash Tools/check-memory.sh` for a [synthetic memory check](Tools/Benchmark.md#memory-check-without-recordings) using Automatic. Run `CLEANUP=openwhispr bash Tools/evaluate-mac.sh` on your Mac for private local measurements. See [device benchmark instructions](Tools/Benchmark.md) and [blinded comparison results and review protocol](Tools/Review.md). Historical Wispr output still leads in the development comparison with OpenWhispr. Device-level parity is unverified.

To compare finished dictations on the same recordings, try the [six-clip Mac pilot](Tools/Benchmark.md#private-audio-review). Listen and enter the spoken words and intended text before seeing either result. The pilot uses Basic cleanup. Its Desktop ZIP has aggregate scores only. The optional blind review contains private transcripts and stays in Application Support. Reserve separate fresh clips for the actual assessment.

If you want to evaluate cleanup without audio, follow the [independent text target workflow](Tools/Review.md#independent-text-targets). It lets one editor set a reference from the raw transcript while a separate reviewer compares unlabeled outputs. It reports differences in wording, punctuation and exact text alongside blind preference. Both workflows run locally.

## Run on your devices

1. From the project folder, run `bash Tools/setup-mac.sh` and enter your Team ID. This checks macOS and Xcode, writes an ignored LocalSigning.xcconfig if absent and opens the project. For manual setup instead, in Signing.xcconfig set DEVELOPMENT_TEAM to your Apple Developer team ID, and replace com.example.flowlocal with a unique reverse-domain ID, e.g. com.yourcompany.flowlocal. FLOW_GROUP follows that value. Use the same signing team for all four targets (Mac, iPhone, keyboard and widget). If automatic signing cannot create the group, register `group.<your chosen ID>` in Developer Certificates, Identifiers & Profiles and enable it on the phone and keyboard IDs.
2. Open **microphonia.xcodeproj** in Xcode. Choose the **MicrophoniaMac** scheme and My Mac, then Run. **Set up dictation** opens until the microphone and Accessibility are allowed, and is also under **Settings → General**. It links to the right System Settings pane, lets you choose your keys and has a box for trying dictation before you use another app.
3. Choose **microphonia** and your physical iPhone, enable Developer Mode if required, and Run. MicrophoniaKeys embeds automatically. Run **Prepare offline speech** in the app's Settings on the phone too. For persistent use install signed Release builds with the same IDs. This runtime requires a physical iPhone.
4. Dictate a short scratchpad note on both devices. Stop to transcribe. The app keeps text history locally. Switch to airplane mode after initial setup to confirm offline operation. For a local Mac field, try TextEdit with the insertion point in a blank document. Press Control–Option–Space to toggle or hold Control–Option–Shift–Space to record. The bottom capsule expands on approach. Click to record or finish, or use × to discard. Change shortcuts in Settings → General. The Mac app must stay running.

## Phone to Mac over Tailscale

Use the same private tailnet on both devices. Mac must be awake and unlocked. Keep the receiver private. Do not use Funnel. The Mac app listens only on 127.0.0.1:8765. Tailscale Serve terminates HTTPS and proxies the request. No SSH, shell, or remote keyboard commands are accepted.

On the Mac, use a current Tailscale CLI with HTTPS and MagicDNS enabled. Check existing services first.

    tailscale serve status

If HTTPS port 443 is unused on this device, run

    tailscale serve --bg http://127.0.0.1:8765

Keep existing services intact if port 443 is already allocated. If port 443 is taken and 8443 is unused, add a separate tailnet-only HTTPS listener with `tailscale serve --bg --https=8443 http://127.0.0.1:8765`. Verify both routes using `tailscale serve status`. Enter `mac.example.ts.net:8443` on your phone, using your actual hostname. To remove only this dedicated listener use `tailscale serve --https=8443 off`. Limit access to your phone with tailnet policy. To remove just this root service when done, if it was dedicated to microphonia, use 'tailscale serve --https=443 off'. The Mac pairing key grants insertion and full notes sync. Treat it as a password. Rotate it in Mac Settings to revoke a phone.

In **microphonia. → Settings** on iPhone enter the Mac's full hostname from Serve, such as mac.example.ts.net, without scheme or path. Transfer the key displayed under **Settings → Connections → Show pairing key** on Mac privately. Tap **Pair and check**. Use **Sync notes with Mac** for manual two-way scratchpad sync. This exchanges all notes including deletion markers, up to a 4 MiB request. A conflicting non-deleted Mac version is retained as a conflict copy. History, styles and learning examples stay local. Deleting a note doesn't delete its history entry.

**Prefer Mac cleanup.** On iPhone, **Settings → connect to mac.** lets you disable this independently of sending text and syncing notes. With pairing and OpenWhispr enabled, the phone checks for the Mac’s 2B model while you speak. Only English text segments after phone substitutions and the style name go to your Mac for cleanup. Audio, the dictionary itself, custom instructions, saved notes and history are not part of the cleanup request. The Mac doesn’t store the request or type it. The phone checks the edit, applies final styling and delivers it to the original destination. Open a recent dictation and look for **openwhispr (mac 2b)**.

If the Mac is unavailable, busy, too slow or proposes an unsafe edit, the phone uses its own model or basic cleanup. Keep the phone model installed for offline use. Custom instructions, verbatim, whole-utterance snippets, Spanish and Arabic stay local. Choosing **Send to Mac** still requires a reachable Mac for insertion; switching off Mac cleanup doesn’t disable that destination.

**Action Button**

1. For remote typing, assign **toggle remote dictation.** from **microphonia.** in Settings → Action Button → Shortcut. Use **cancel dictation.** to discard a recording. For text fields on the phone itself, use **keyboard dictation.** instead.
2. First test from the Send to Mac tab. Then open Chrome Remote Desktop, click an editable Mac field, hold the Action Button once and wait for Listening / haptic before speaking. Trigger it again to finish. Leave the cursor still until insertion completes.
3. If iOS blocks cold background recording, tap the keyboard icon in **dictation.** before switching to Remote Desktop. Start within 30 seconds. The mic indicator stays lit while ready. If the OS still prevents background activation, use Send to Mac in the foreground. Calls and competing microphone users can interrupt recording.
4. The Mac checks the focused accessible element and selection at both ends of a recording. It declines unsupported roles, and protected fields it can identify. Dictation, including from a paired phone, is typed into a terminal as a single line. It never sends Return. Apps with limited Accessibility support, custom editors or secure fields may reject injection. Keep sensitive text out of untrusted apps and check the destination. Manual copy is available in History. A failed target check prevents phone dictation from recording; dictation started on the Mac records anyway and offers the text above the bar. If phone delivery fails after recording, refocus a field and choose **Retry Mac** from phone History. A request UUID prevents ordinary duplicate deliveries. Check the destination before retrying after a crash or storage failure.

## Keyboard

Enable **microphonia.** (MicrophoniaKeys) in iPhone Settings → General → Keyboard → Keyboards → Add New Keyboard. Allow Full Access for the App Group channel and to open the app. This grants broad keyboard privileges. The extension has no networking code and only uses text context in memory to capitalise, punctuate and detect a field change.

Tap letters for light haptic feedback on supported phones, or glide through the letters of an English word and lift to insert it. Tap an alternative above the keys to replace the word. Backspace immediately after a swipe removes the whole word. Email, URL and number fields stay tap-only. Double-tap shift for caps lock, double-space for a full stop, or hold space to move the cursor.

Swipe typing works offline with a [filtered, frequency-ranked English word list](Keyboard/English-LICENSE.txt) derived from Google Books Ngrams and ENABLE. It doesn’t autocorrect individual taps.

**Without switching apps:** prepare offline speech once and allow Live Activities for microphonia. Assign **keyboard dictation.** in Settings → Action Button → Shortcut, or make a shortcut with that action and add it to Control Center. With the phone unlocked and the microphonia keyboard visible in your text field, run the shortcut. Wait for the recording indicator, speak, then tap stop on the keyboard or run the shortcut again. Each recording closes the mic, even if you previously chose a timed session. If the keyboard can’t connect or Live Activities are off, use the manual route.

**Manual start:** tap the round mic. If iOS doesn’t open **microphonia.**, open **dictation.** in the app and tap the keyboard icon at the top right. Swipe back, tap the text field, tap the mic, talk, then tap the stop square. The sliders button chooses the writing style. Typing pauses during dictation. **×** discards the recording.

The mic defaults to one recording. The orange dot appears while you return to the keyboard (up to 30 seconds). In this mode, stop or cancel releases the mic immediately, even while the app is transcribing.

For several messages, choose 5, 15 or 60 minutes in the app or in the ready keyboard’s sliders menu **before** recording. The timer restarts after each recording. Choose **always ready** for no idle timeout. The mic and orange indicator stay on between messages, but idle audio is discarded. Other audio may stay paused and the mic uses battery. The stop square finishes a message. To end the session, choose **turn off mic.** in the sliders menu or **turn off keyboard mic.** in **dictation.** If iOS interrupts the session or terminates the app, you may need to turn the mic on again.

Do not switch fields during recognition, or the text is left in History. No microphone activation is attempted from the keyboard extension itself. Host suspension, lost focus, secure fields and apps that exclude custom keyboards can prevent input. Clips auto-stop after nine minutes.

## Personalization and privacy

Use **Learn** on Mac or **my voice.** on iPhone to import dictations.json and dictionary.json separately from Files on each device. They are read locally, with no need to upload more material. Terms start disabled. Review personal email spellings and snippet expansions first. A snippet triggers only for an exact full utterance. **Very casual** lowercases all English output, including vocabulary, snippets and case-sensitive links or commands. Use another style to preserve capitals. Verbatim bypasses all substitutions. In History use **Correct** to approve your preferred wording. Review suggested spellings before adding.

The original export produced 99 development candidates and 25 evaluation-only examples. The importer separates changed and unchanged examples, reserves every fifth in each group starting at the third, and ignores user_edited and metadata. Approve only faithful examples. Apple Intelligence can use up to three matching approved examples. OpenWhispr uses the selected instructions and enabled vocabulary for that style. Its dictionary prompt has a 320-byte budget. Pronunciations apply to whole words inside sentences, including basic cleanup, before model generation. If a correction joins the same letters into a single word, History can offer to remember the pronunciation. Check the suggested spelling and scope before saving. No personal LoRA is trained, and the imported examples never become weights.

Medical and Developer modes check word order and protect units, numeric values, flags and identifiers. These checks are heuristic. A mistaken recognition or an enabled replacement can still introduce a factual error. Review consequential output against the original and check all clinical details.

Content is stored in a local Application Support/FlowLocal/library.json per app, with normal OS file protection, not an encrypted database. OS backups may include app data. Pairing secrets are in Keychain. Active captures use temporary CAF files removed after processing or cancellation. An armed microphone discards idle buffers. Keyboard results briefly pass through App Group defaults. Avoid live patient data until security and device behavior are independently verified.

## Checks

Run `swift test` from this directory. For a quick [meaning preservation check](Tools/Benchmark.md#meaning-preservation-check) on 36 synthetic edits, run `swift test --filter GuardChallengeTests`. The guard checks word order and repeated conditions. It can still miss changes to meaning, so review important text before sending.

Optional private fixture check for the original exports

    DICTATIONS="$HOME/Desktop/WisprExport/dictations.json" TERMS="$HOME/Desktop/WisprExport/dictionary.json" swift test

On the Mac run 'bash Tools/check-apple.sh' for unsigned compilation, then test on hardware. For read-only local ASR benchmarking, after asset installation run 'bash Tools/benchmark.sh'. It only reads nonarchived Wispr history entries containing both audio and ASR. It skips unrecognized formats, including raw Opus chunks. Pass an optional absolute path to a JSON object mapping transcriptEntityId to manually verified text for paired word error rates. Without references the tool reports timings, memory and coverage only. Use fresh matched recordings for formal evaluation. See [the benchmark guide](Tools/Benchmark.md).

Test duplicate retries, changed selection, Mac sleep, interrupted recording, cancel, offline use, note conflicts, missing permissions and keyboard expiry. Measure stop-to-text time on each device and network delivery separately. Targets are 1.5 s for short warm clips and 500 ms for delivery on a healthy tailnet. No accuracy or speed parity claim is established.

After launching MicrophoniaMac run **bash Tools/check-receiver.sh**. An HTTP 403 for this deliberate unauthenticated probe is expected. It checks the local listener before setting up HTTPS. Use Pair and check from your phone to confirm authenticated end-to-end connectivity.


## Mac bar and playback checks

Build **MicrophoniaMac** in Xcode. Allow Microphone and Accessibility, prepare speech in Settings, then place the cursor in TextEdit.

1. Move the pointer near the bottom centre of the usable screen above the Dock. A 40 × 8 point capsule expands into a microphone for cursor dictation, a circle for recording a note and an optional Scratchpad button. Hover over the microphone to see the shortcut. Move away to collapse it. With Reduce Motion enabled the transition is immediate.
2. Start from the capsule. Check that TextEdit stays focused, the meter responds to speech and the timer advances. Stop and wait for insertion. Repeat and press × to discard without inserting anything.
3. Under **Settings → General**, click **Change** next to an action. Use a combination with Control, Option or Command, an F-key, a single modifier or an extra mouse button. Escape cancels capture. Check toggle and hold separately after relaunch. Registered combinations can conflict with other apps. Single modifiers and extra mouse buttons pass through and can also trigger other actions. macOS can reserve Globe or function keys.
4. Play a video. During Mac recording, the default output is muted if the device supports hardware or software mute. Verify that stopping, canceling and switching output devices restore any mute applied by microphonia. Start with an already muted output and confirm it stays muted. If a force quit leaves a device muted, unmute it in Control Center.
5. **Pause what's playing** is on by default. Play a video in a browser or TV app, dictate and check that it pauses and then resumes. Something you had already paused should stay paused. It relies on a private macOS media interface, so a macOS update can break it. These settings apply to recordings made on the Mac, including scratchpad recordings. Receiving text from the phone does not change Mac playback.
