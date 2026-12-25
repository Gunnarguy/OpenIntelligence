# Test Documents for RAG Pipeline Validation

These are six small files for checking an import by hand. No automated test reads them; the tests make their own files or
use the ones in `Benchmarks/`. The sizes, messages and log lines below were checked against 5.9's code on 2026-12-24.

## Test Coverage

### Basic Functionality Tests
- `sample_1page.txt`: a one-page text document (189 words)
- `sample_technical.md`: technical Markdown with code blocks
- `sample_unicode.txt`: accented letters, other scripts, emoji and symbols

### Edge Case Tests
- `sample_empty.txt`: an empty file
- `sample_special_chars.txt`: almost only symbols
- `sample_whitespace.txt`: a short text with a lot of extra whitespace

### Real-World Tests
- There is no long document here, so add your own PDFs.
- One page, 10 pages and 100 pages are good sizes to try.

## Testing Workflow

1. **Import a file** in the Documents tab with Add Document.
2. **Check the Xcode console** for `[DocumentProcessor] Created N structure-aware chunks` and
   `[RAGService] Stored N chunks in FTS5 chunk index`. For text and Markdown a passage aims for 260 words and can't be
   longer than 310, so `sample_1page.txt` should give one or a few passages.
3. **Ask about the document** in the Chat tab.
4. **Tap a citation** and check that the passage it opens says what the answer says.

## Success Criteria

- Every file except `sample_empty.txt` imports.
- `sample_empty.txt` is refused with "Document contains no text", and the app keeps running.
- The passages hold readable text.
- A question about a file finds a passage from that file.

There is no time limit to check against. Import time depends on the device and on whether pages have to be read as images.

## Corrections

- **2026-12-24.** This page said to expect about one passage per 300 to 350 words, and a processing time under 5 seconds for most documents. The passage sizes are 260 and 310 words, and no record or test behind the 5 seconds was found. `[evidence_level: code_verified, confidence: exact for the sizes, evidence_source: SemanticChunker+Chunking.swift:80-91 at 5.9]`
- **2026-09-29.** This list used to name `sample_long.txt`, a very long document (over 10,000 words). No such file is in this folder or in any commit (`git log --all -- '*sample_long.txt'` is empty), so the long-document case has no fixture here.
