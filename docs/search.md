# Search

How transcript search will work, and why. Written 2026-12-26.

## Decision

Search is built in and shared by the browser page and `aforesaid search`. Only a built-in search can jump to the moment and play it, filter
by person, date, language or recording, and forget a deleted recording at once. Transcripts are also saved as Markdown, so `grep`, Spotlight
and agents still work.

## Version 1: words

SQLite FTS5, included in macOS, over two columns per sentence:

1. **Base forms.** Each word is reduced to its dictionary form by Apple's `NLTagger` (`.lemma`), and so is the query.
2. **The text as spoken,** for exact phrases and for parts of words with FTS5's `trigram` tokenizer.

An exact phrase ranks above separate words. Filters never change the ranking.

Tested on macOS 27.2 from a plain Swift program:

| Search | Trigram index alone, text has "встречу" | Base form |
|---|---|---|
| встречу, ВСТРЕЧУ | found | встреча |
| встреч | found | встреча |
| встреча | **not found** | встреча |
| встречами | not tried | встреча |

Base forms were also right for "решения", "договорам", "релизам", "приняли", "decided", "meetings" and "were". Not tested: macOS 26,
names, slang, English words written in Cyrillic, and single-word queries where the language must be guessed.

Speech models misspell names, so typo-tolerant search could help later. The `trigram` index can supply the candidates.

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
