# time: Date and time in Zig: instants, civil dates, time zones, and spans. `just --list` shows the recipes.
# AGENTS.md holds the working conventions.

[private]
default:
    @just --list

[doc("Unit tests")]
[group("test")]
test:
    zig build test --summary all

[doc("Lint Zig, Nix, Markdown, the workflows, and this justfile: ziglint (rules and fmt), nix fmt, oxfmt, actionlint, zizmor, and just --fmt")]
[group("lint")]
lint:
    ziglint
    ziglint fmt --check src build.zig
    nix fmt -- --ci
    oxfmt --check README.md AGENTS.md .github
    actionlint
    zizmor .
    just --fmt --check

[doc("Format everything lint checks")]
[group("lint")]
fmt:
    ziglint fmt src build.zig
    nix fmt
    oxfmt README.md AGENTS.md .github
    just --fmt

[doc("Run the fuzz targets once; add --fuzz=COUNT to search: just fuzz --fuzz=10000")]
[group("test")]
fuzz *ARGS:
    zig build fuzz {{ ARGS }}

[doc("Run benchmarks (fast by default); args pass to the binary: just bench --benchtime=250ms --filter=Placeholder")]
[group("bench")]
bench *ARGS:
    zig build bench -- {{ ARGS }}

[doc("Run every benchmark once: proves the suite builds and runs, without measuring")]
[group("bench")]
bench-smoke:
    zig build bench -- --benchtime=8x --count=1 --no-env

[doc("Everything CI runs")]
[group("ci")]
ci: test bench-smoke lint
