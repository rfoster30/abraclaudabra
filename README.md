<img src="resources/AppIcon.png" width="128" alt="Rabbit ears coming out of a magician's hat">

# Abraclaudabra

Say the magic word, and your Mac starts a voice call with Claude. No keyboard, no Siri.

- **"Abraclaudabra"** calls Claude in the chat or session you're looking at, or opens a new chat from any other app.
- **"Hocus Pocus"** calls Claude Duet, if you have it.
- Plain "Abracadabra" works too, and you can change both magic words in Settings.

The hat in the menu bar shows what it's doing: ears up means it's listening, ears tucked in means it's off.

## Privacy

Speech is recognized on your Mac while it waits. No audio is recorded or sent anywhere, and the app has no networking code. Once a call starts, Claude hears you, as in any voice call.

It stops listening during calls, while another app uses the mic, while the Mac is locked or its screen is off, and after 5 idle minutes on battery.

Anyone near your Mac can say the magic word. It can only start a call.

## Requirements

macOS 14 or later, and the Claude desktop app, signed in. It needs access to the microphone, speech recognition, and Accessibility (to press Claude's voice button).

## Build

With Xcode installed:

```
./build.sh
```

This runs the checks and puts a disk image in `dist/`. Without a Developer ID certificate, macOS warns on first open, and each new build needs Accessibility allowed again. See the top of `build.sh` for signing and notarizing.

| File | What's in it |
|---|---|
| `main.swift` | Listening, starting calls, pausing, the menu, and the checks |
| `Phrase.swift` | Magic words and how they're matched |
| `Settings.swift` | The setup and settings window |
| `MenuHat.swift` | The menu bar icon |
| `icon.swift` | Draws the app icon |

---

An unofficial helper, not made by or affiliated with Anthropic.
