# Search

How transcript search works, and why.

## Decision

Search is built in and shared by the browser page and `aforesaid search`. Only a built-in search can jump to the moment and play it, filter
by person, date, language or recording, and forget a deleted recording at once. Transcripts are also saved as Markdown, so `grep`, Spotlight
and agents still work.

## How it works

`SearchIndex` holds each sentence of the newest transcript, or of the live text if there is no other, in one SQLite file, `index.sqlite`. It
has two FTS5 tables, which are included in macOS:

1. **Forms.** Every word as it is and in its dictionary form from Apple's `NLTagger`. Each word is looked at alone, in the text and in a
   search, so both come to the same answer.
2. **Parts.** The sentence with the `trigram` tokenizer, for parts of words and whole phrases.

A sentence is found if it has all the words, each in either way. The exact text comes first, then the newest call. е and ё are the same.

- macOS brings English word forms, but may have to fetch the Russian ones from Apple. The app asks for them at its start, and indexes
  everything again at the first start after they arrived. Until then "встреча" still finds "встречу", but "встречами" does not.
- macOS does not know words like "деплой". Their last letter is left out when looking for parts, which finds "задеплоили".
- **The index can be deleted at any time** and is made again from the recordings, also when it is damaged or of another version
  (`aforesaid search --rebuild`). Names are not in it. They are looked up for each result, so a renamed person needs no new index.
- A deleted recording leaves it before the app says that it is deleted. SQLite then overwrites the text in the file, and a test looks for the words in the bytes.
- New texts are added in quiet moments, never while something is being recorded. A search during a call finds what was known before it.
- What is searched for goes into the body of a request, never into an address or a log. The page keeps it in
  the history of its tab, not in the browser's.

Measured on an M4 Pro with 300 made-up recordings of an hour, 270,000 sentences: 10 seconds to build, 178 MB, and 0.03 to 0.14 seconds for a
search with the command.

Not in it: translations, summaries and titles. Not tested: macOS 26, slang, and English words written in Cyrillic beyond a few. Speech models
misspell names, so typo-tolerant search could help later; the parts can supply the candidates.

## Later: meaning

Finding "budget" when you ask about money needs an embedding model, which turns each sentence into numbers that are close for similar
meanings. It is left out of version 1: it adds a model, memory and indexing time, and an agent can already try several wordings through the
CLI. Add it only if real searches fail.

## How memex does it

[memex](https://github.com/nicosuave/memex) (MIT, Rust, read at `f1bf4b5`) searches agent conversations.

- **It has no typo-tolerant search.** Its docs use "fuzzy concepts" for search by meaning (`--mode semantic`).
- **Words:** Tantivy with BM25 ranking. For four or more words, an exact phrase comes first. The `en_stem` tokenizer handles only English
  word forms, so it would not match Russian ones.
- **Meaning:** optional and off unless embeddings are turned on. An embedding model makes one vector per text, and `usearch` finds the
  closest by cosine similarity.
- **Hybrid:** runs both and merges them by position in each list, `1 / (60 + rank)`, so the two kinds of score never have to be compared.
- **Default model:** EmbeddingGemma 300M, 768 numbers per text. It is not a chat model. memex lists it as its best and slowest choice.
  Smaller ones are MiniLM, BGE, Nomic and Potion.
- **ONNX Runtime** runs those models through the `fastembed` library, except Potion. It works on macOS, Linux and Windows, and the default
  is the CPU.

**What we take:** exact phrase first, merging by rank if we add meaning, and never mixing vectors from different models.

**A warning for us:** memex stopped using Core ML by default because EmbeddingGemma overflowed in 16-bit numbers on the GPU and returned
invalid vectors (`src/embed.rs:271-274`). If we convert an embedding model, compare its output with the original first.

We do not need ONNX: we only target Macs, and our models already run on MLX and Core ML.
