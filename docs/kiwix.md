# kiwix

[kiwix-serve](https://kiwix.org) hosts offline copies of wikis (Wikipedia,
Stack Exchange, …) packaged as **ZIM files** — the self-contained archive
format the Kiwix project distributes. Browse at `https://kiwix.example.com` /
LAN `:8085` (Authelia-gated; kiwix-serve has no auth of its own).

## How it's wired

The container runs `kiwix-serve '*.zim'` over the read-only bind mount
`./zim → /data`: every ZIM dropped into `kiwix/zim/` appears in the library
after a restart (`./homeserver.sh restart kiwix`).

The one operational quirk: **kiwix-serve exits immediately if the glob
matches nothing**, so the stack can't start until at least one ZIM exists —
that's why downloading one is part of README step 5:

```sh
wget -P kiwix/zim/ https://download.kiwix.org/zim/wikipedia/wikipedia_en_simple_all_maxi.zim
```

Catalogue at <https://library.kiwix.org> (full English Wikipedia ≈ 100 GB;
the `_maxi` variants include images, `_nopic` don't).

## State

`kiwix/zim/*.zim` is gitignored (multi-GB binaries don't belong in git) and
sits on the rsync `--delete` exclusion list. The files are the only state —
"updating Wikipedia" means downloading the newer monthly ZIM, deleting the
old one, restart. No accounts, no database, nothing else to back up (the
ZIMs themselves are re-downloadable; back them up only to save bandwidth).
