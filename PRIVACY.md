# microphonia. privacy policy

Effective December 26, 2026 · Mustafa Boorenie

Microphonia does not require a Microphonia account. The developer does not operate a dictation server, receive your audio or transcripts, sell your information, track you across services, or include advertising or analytics SDKs.

## On your devices

On iPhone, optional speaker filtering uses a short voice sample to create a numeric voice profile. The enrollment recording is temporary. The profile stays on your phone, excluded from backup, until you delete it in my voice. Turning filtering off keeps the profile for later. Matching runs locally before transcription. This is not authentication: nearby voices can still get through, particularly during overlapping speech.

- The host app uses your microphone to record dictation and Apple’s on-device speech tools to recognize it. Temporary audio is removed after processing or cancellation. An enabled keyboard session can keep the microphone active between recordings; idle audio is discarded. Stop the session in Dictation to release the microphone.
- Text history, original transcripts, notes, preferences, usage statistics, vocabulary and corrections are stored locally and may be included in system backups. Mac history can also include the destination app name. Turn that off in Mac privacy settings. History and notes are separate: deleting one does not delete copies in the other. Remove unwanted items in the app. Removing the iPhone app removes its private local data, not copies on another device or backups.
- The keyboard uses surrounding text in memory for typing and to check whether the field changed. Full Access allows communication with the host app through a shared app group. The keyboard shares a temporary random token and writing style, not the text in the field, so the keyboard dictation shortcut can target the original field. Its Live Activity shows recording status and elapsed time, not the transcript. Keyboard dictation results pass through shared storage. The extension does not send keystrokes to the developer. A receiving app can read text you insert. Copied text goes to the system clipboard.
- Automatic language detection runs offline using a model included in the iPhone and Mac apps. It does not contact Hugging Face. Apple supplies any missing speech assets. Personal builds also offer an optional OpenWhispr download from Hugging Face for on-device English cleanup. When providing downloads, these services or their delivery providers may receive network information such as your IP address. The app does not send dictation content with these requests.

## Optional transfers you control

If you pair a Mac, the pairing secret is held in Keychain. With Mac cleanup enabled, the phone sends English text segments after substitutions and the selected style to that Mac over Tailscale, not audio. The Mac returns edits and does not add those requests to its history. In personal builds Mac cleanup is enabled by default after pairing; switch it off under Connect to Mac. The App Store configuration requires choosing the paired Mac for cleanup. Sending text to the Mac for insertion and manually syncing scratchpad notes (including deletion markers) are separate actions. Your own devices and tailnet configuration control those transfers. Rotate the Mac pairing key to revoke access.

Apple processes optional one-time tips. StoreKit provides purchase status and transaction identifiers for verification and completion. The app does not send those details to a developer server or store payment card information. Apple may provide App Store sales and diagnostics reports under its own terms. See [Apple](https://www.apple.com/legal/privacy/), [Hugging Face](https://huggingface.co/privacy), [Tailscale](https://tailscale.com/privacy-policy) and [GitHub](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement) for their policies.

## Questions and requests

Contact the developer through [microphonia support](https://github.com/mustafa-boorenie/microphonia-app/blob/main/SUPPORT.md). GitHub issues are public. Never post private recordings, transcripts, health information, pairing keys or payment details. This page will identify the effective date of any updates.
