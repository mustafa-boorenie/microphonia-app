# microphonia. privacy policy

Effective December 30, 2026 · Mustafa Boorenie

Microphonia does not require an account. The developer does not operate a dictation server, collect or receive your audio or transcripts, sell your information, track you across apps or websites, or include advertising or analytics SDKs.

## On your devices

On iPhone, optional speaker filtering uses a short voice sample to create a numeric voice profile. The enrollment recording is temporary. The profile stays on your phone, excluded from backup, until you delete it in **my voice.** Turning filtering off keeps the profile for later. Matching runs locally before transcription. This is not authentication: nearby voices can still get through, particularly during overlapping speech.

- **Microphone and speech recognition:** Both the host app and the iPhone keyboard use your microphone strictly on demand and Apple’s on-device speech recognition tools (`SpeechAnalyzer`) to transcribe speech locally. Temporary audio is discarded immediately after processing or cancellation. When dictating inline from the iPhone keyboard, the microphone opens only while you are actively recording and stops as soon as you tap stop, cancel, or dismiss the keyboard. If you explicitly enable an optional timed or always-ready host keyboard session, idle audio is discarded until you stop the session in **dictation.**
- **Local storage:** Text history, original transcripts, notes, preferences, usage statistics, vocabulary and corrections are stored locally on your device and may be included in system backups. Mac history can also include the destination app name; you can turn that off in Mac privacy settings. History and notes are separate: deleting one does not delete copies in the other. You can delete individual items or uninstall the app to remove its local data (removing the app does not delete copies on another paired device or OS backups).
- **Keyboard extension:** The keyboard uses surrounding text in memory only for typing, punctuation, spacing, and detecting field changes. Full Access allows sharing your local vocabulary/settings and saving completed keyboard dictations into your local app history through an on-device App Group container, as well as running on-demand inline microphone dictation. The extension contains no telemetry and never sends keystrokes or audio to the developer or any third party. A receiving app can read text you insert, and copied text goes to the system clipboard.
- **Language detection and models:** Automatic language detection runs offline using a model bundled inside the iPhone and Mac apps; it does not contact Hugging Face. Apple supplies missing on-device speech assets. Personal (non–App Store) builds also offer an optional OpenWhispr model download from Hugging Face for on-device English cleanup. When downloading speech assets or optional models, Apple or the model host may receive standard network metadata such as your IP address. Microphonia never sends dictation content with these requests.

## Optional transfers you control

If you pair a Mac, the pairing secret is stored in Keychain (`WhenUnlockedThisDeviceOnly`). With Mac cleanup enabled, the phone sends English text segments (after local substitutions) and the selected style to your own Mac over Tailscale, never audio. The Mac returns edits and does not add those requests to its history. In personal builds Mac cleanup is enabled by default after pairing; you can switch it off under **connect to mac.** The App Store configuration requires explicitly choosing the paired Mac for cleanup. Sending text to the Mac for insertion and manually syncing scratchpad notes (including deletion markers) are separate actions controlled exclusively by your own devices and tailnet. Rotate the Mac pairing key at any time to revoke access.

Apple processes optional one-time tips via StoreKit. StoreKit provides purchase status and transaction identifiers for local verification and completion. The app does not send payment details to a developer server or store card information. Apple may provide aggregated App Store sales and crash diagnostics reports under its own terms. See [Apple](https://www.apple.com/legal/privacy/), [Hugging Face](https://huggingface.co/privacy), [Tailscale](https://tailscale.com/privacy-policy) and [GitHub](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement) for their policies.

## European Union (GDPR) and worldwide rights

Microphonia is designed for worldwide and European Union use with privacy by default. Because all audio capture, speech recognition, cleanup, and storage run locally on your own devices and no personal data is transmitted to or held by the developer, there is no server-side profile to access, export, or erase. You maintain full direct control over all local data on your device and can view, edit, or permanently delete history, notes, dictionary entries, and voice profiles inside the app at any time, or remove all app data by uninstalling the app.

## Questions and requests

Contact the developer through [microphonia support](https://github.com/mustafa-boorenie/microphonia-app/blob/main/SUPPORT.md). GitHub issues are public: never post private recordings, transcripts, health information, pairing keys or payment details. This page shows the effective date of any updates.
