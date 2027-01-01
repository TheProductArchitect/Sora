# Wilma for Mac

[![Wilma for Mac: hold a key and say it](https://venugopinath.me/wilma/og.png)](https://venugopinath.me/wilma)

A voice assistant for macOS that runs from the menu bar. By default, speech is transcribed on the Mac and answers come from a
local model. If you allow it, Claude Code or another service you choose can answer instead.

## Download
**[Download Wilma](https://github.com/TheProductArchitect/Wilma/releases/latest)** for Macs with Apple silicon and macOS 26 or later. Open the file, drag Wilma to
Applications, then allow Microphone, Accessibility and Screen Recording when it asks.

Dictation works straight away. For answers about your screen, Wilma helps you pick a local model through [Ollama](https://ollama.com).

## Use
- Hold Left Option to dictate, hold Right Command to ask about your screen or write a reply.
- Double-tap either key to listen hands-free; tap once to finish. Escape cancels.
- While Wilma listens you can click, type and scroll. Only Escape or the same key ends it.
- Highlight text in Wilma's windows to copy it, or click an answer or transcription to copy all of it.
- With Right Command, scroll while you talk and Wilma reads each new view.
- "fact check this" or "search the web for..." searches, after showing you the terms.

## What it asks for, and what leaves your Mac
macOS asks for three permissions, which is a lot for a small app. Here is what each is for:
- **Microphone:** to hear you while you hold or double-tap a key.
- **Accessibility:** to notice those keys, type for you, and check that you're still in the same window and not in a password field.
- **Screen Recording:** to see the window you're asking about. Plain dictation never looks at it.

Nothing you say or see is sent anywhere unless you turn on or ask for one of these:

| If you | What is sent | Where |
|---|---|---|
| Allow Claude | Your request and a picture of the window | Anthropic |
| Pick another online service for answers | The same, or just the words in the window if the model can't see pictures | That service |
| Pick an online transcriber | The recording | That service |
| Ask for a web search | Search terms, which you see first | DuckDuckGo, then the pages it finds |

Things that look like passwords, keys or card numbers are blacked out before a window goes to an online model. It works by recognising patterns, so it can miss some.
History is encrypted on your Mac and can be turned off. Wilma has no account, analytics or ads. It does go online to download the models you choose.

## Models
Pick who answers in Settings > Assistant, or under Assistant in the menu. Both show what is in use. Who transcribes your voice is a separate choice, below.
- **On this Mac:** any open model in [Ollama](https://ollama.com), such as Qwen, Llama, Gemma or DeepSeek R1. Choose Local Model finds the ones you
  have or downloads one by name. LM Studio works too.
- **Claude**, through Claude Code.
- **With your own API key:** OpenAI, DeepSeek, Gemini, Groq, OpenRouter, or any service that works like OpenAI's. Set them up in Settings > Assistant. Keys are kept in
  your Keychain, and the company charges you for what you use. ChatGPT and Gemini subscriptions don't include API use.

Models that can't see pictures get the words on your screen, read by your Mac.

## Transcription
Apple's transcribers are used unless you change it, and nothing you say leaves your Mac. In Settings > Transcription you can pick from over 60 languages and regions, or have
recordings transcribed by something else:
- **Parakeet or Whisper, on this Mac.** Run `brew install whisper-cpp`, then download a model in Settings (148 to 669 MB). Nothing leaves your Mac.
  Try [Parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) (by NVIDIA, CC BY 4.0) first for English and 24 other European languages, and Whisper Large for the rest.
- **OpenAI, or Whisper on Groq,** with your own API key.
- **A server you run yourself,** for example `whisper-server -m ggml-large-v3-turbo.bin --inference-path /v1/audio/transcriptions`.

If one of these fails, you get Apple's transcription instead.

Not sure which to use? Under "Which one hears you best?" in Settings > Transcription, say a few sentences and see what Apple and each model you have downloaded
wrote, side by side. The recording stays on your Mac and isn't saved.

## Learning from your corrections
Turn on "Learn from my corrections" in Settings > You. After typing what you dictated, Wilma looks at that text box for up to two minutes. If you change a word to one
like it, Wilma remembers the pair, encrypted on your Mac, and gets it right next time.
- A word that isn't in the dictionary is fixed after one correction. An everyday word that should be a name, such as "cloud" for "Claude", takes two.
- One everyday word for another, such as "there" and "their", is listed but only fixed if you tick it. Changing a fixed word back stops the fix.
- Password fields and the apps you keep private are skipped. It can't learn in apps that don't show macOS their text, or in languages written without spaces.

## Security alerts
If netwatch, a separate local security monitor, is installed in `~/netwatch`, its alerts are under Netwatch in the menu, with a count of new ones beside the icon.
Wilma reads `~/netwatch/data/alerts.json` and never runs netwatch.

## Self-repair
Wilma reopens itself after a freeze or crash, and starts afresh if a recording gets stuck. If you built Wilma yourself and Claude is on, Claude Code then
looks for the cause in a copy of the source (file tools only, no shell), and a second pass reviews the fix. A fix that compiles
and passes review appears in the menu as "Fix Ready to Review"; nothing is installed until you choose Install Fix.
Each kind of problem is sent at most once a day, three a day in all. Turn it off in Settings > Privacy.
Reports, patches and logs are in `~/Library/Application Support/Wilma/Repair/incidents`. They never hold audio, screenshots or your words.

## Give it your own name
It's Wilma unless you say otherwise. Change the name in Settings > Assistant, and it's used in the window, the menu and answers, and you can say it at the start
of a request ("Ada, summarise this"). The app itself stays Wilma in Applications and in macOS's permission lists.

## Microphones
Wilma uses whichever microphone your Mac uses, and follows along when that changes, even while you talk. To always use a particular one,
choose it under Microphone in the menu or in Settings > Transcription. If it isn't connected, Wilma uses the Mac's until it is back.

## Build it yourself
    ./install.sh

Needs macOS 26 or later and Xcode. Dictation works on its own. For answers, use [Ollama](https://ollama.com) (the app finds models
you already have or helps you download one, from about 4 GB) or Claude Code.
Allow Microphone, Accessibility and Screen Recording. Without a signing certificate, every new build asks again.

`./build.sh test` makes a separate copy in `build-test/` with test shortcuts. Never install that one.

## Layout
    Sources/App      app lifecycle, hotkeys, paste safety, self-repair
    Repair           the script that reopens, diagnoses and installs
    Sources/Voice    recording and on-device transcription
    Sources/Screen   screenshots and scroll reading
    Sources/Models   Claude Code, Ollama and other services
    Sources/Web      search and page reading, with its safety rules
    Sources/Privacy  secret redaction and speech cleanup
    Sources/UI       window, orb, pill, settings
    Sources/History  encrypted history and charts

## License
[MIT](LICENSE)
