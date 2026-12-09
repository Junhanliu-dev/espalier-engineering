# Knowledge

What past changes taught that the code does not show: a pitfall, an implicit
rule, why something is the way it is. One file per entry. Each entry opens
with `keywords:` (the words a future request would use) and a one-sentence
`# heading`. The pipeline matches the keywords against each new requirement
(`knowledge_match`) and reads only the entries that match. `knowledge_index`
prints the index, one line per entry; `knowledge_add` writes an entry. No
index file is stored, so two changes adding entries at once never conflict.
