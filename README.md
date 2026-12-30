# Wilma for Mac

[![Wilma for Mac: hold a key and say it](https://venugopinath.me/wilma/og.png)](https://venugopinath.me/wilma)

A voice assistant for macOS that runs from the menu bar. Speech is transcribed on the Mac; answers come from a local
model (Ollama) or, if you allow it, Claude Code.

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

## Security alerts
If netwatch, a separate local security monitor, is installed in `~/netwatch`, its alerts are under Netwatch in the menu, with a count of new ones beside the icon.
Wilma reads `~/netwatch/data/alerts.json` and never runs netwatch.

## Self-repair
Wilma reopens itself after a freeze or crash, and starts afresh if a recording gets stuck. If you built Wilma yourself and Claude is on, Claude Code then
looks for the cause in a copy of the source (file tools only, no shell), and a second pass reviews the fix. A fix that compiles
and passes review appears in the menu as "Fix Ready to Review"; nothing is installed until you choose Install Fix.
Each kind of problem is sent at most once a day, three a day in all. Turn it off in Settings > Privacy.
Reports, patches and logs are in `~/Library/Application Support/Wilma/Repair/incidents`. They never hold audio, screenshots or your words.

## Build it yourself
    ./install.sh

Needs macOS 26 or later and Xcode. Dictation works on its own. For answers, use [Ollama](https://ollama.com) (the app finds models
you already have or helps you download one, from about 4 GB) or Claude Code.
Allow Microphone, Accessibility and Screen Recording. Without a signing certificate, every new build asks again.

`./build.sh test` makes a separate copy in `build-test/` with test shortcuts. Never install that one.

## Layout
    Sources/App      app lifecycle, hotkeys, paste safety, self-repair
    Repair           the script that reopens, diagnoses and installs
    Sources/Voice    on-device transcription
    Sources/Screen   screenshots and scroll reading
    Sources/Models   Claude Code and Ollama
    Sources/Web      search and page reading, with its safety rules
    Sources/Privacy  secret redaction and speech cleanup
    Sources/UI       window, orb, pill, settings
    Sources/History  encrypted history and charts

## License
[MIT](LICENSE)
