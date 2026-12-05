# Vendored upstream code

These folders are complete, **unaltered** copies of the upstream repositories that the plugins
are built from. They are kept here, rather than as git submodules or downloads at build time,
so that the plugins can always be rebuilt even if an upstream repository moves or disappears.

Each folder holds every file tracked by upstream at the commit shown, exported with
`git archive`, including upstream's own licence files. Nothing in them is changed. The plugins'
own code lives in `../imbe-plugin` and `../codec2-plugin`. Where a plugin needs different
behaviour from the library (for example per-channel random generators), it does that from its
own code, at link time, and never by editing these files.

| Folder | Upstream | Version | Commit | Licence |
| --- | --- | --- | --- | --- |
| `imbe_vocoder/` | <https://github.com/g4klx/imbe_vocoder> | master, 2026-03-13 (no release tags upstream) | `8a6800d3255abb88b10af96d73bbe175f4f93de7` | GPL (see `COPYING`, `LICENCE`, `AUTHORS`) |
| `codec2/` | <https://github.com/drowe67/codec2> | release tag `1.2.0` | `06d4c11e699b0351765f10398abb4f663a984f36` | LGPL-2.1 (see `COPYING`) |

`../.gitattributes` marks this folder `-text`, so git stores and checks out the files byte for
byte, including upstream's CRLF line endings.

## Updating a copy

Replace the whole folder with a fresh export, never edit files in place:

```
git clone https://github.com/drowe67/codec2.git /tmp/codec2
git -C /tmp/codec2 checkout <tag>
rm -r vendor/codec2 && mkdir vendor/codec2
git -C /tmp/codec2 archive HEAD | tar -x -C vendor/codec2
```

Then update the table above, rebuild, run the plugin's tests (`make test`) and bump the
plugin's version.
