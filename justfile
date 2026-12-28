# time: Date and time in Zig: instants, civil dates, time zones, and spans. `just --list` shows the recipes.
# AGENTS.md holds the working conventions.

markdown := "README.md AGENTS.md CHANGELOG.md THIRD_PARTY.md docs/content docs/config.toml docs/slop .github"

[private]
default:
    @just --list

[doc("Run unit tests, guide examples, and fuzz seeds")]
[group("test")]
test:
    zig build test --summary all

[doc("Lint Zig, Nix, Markdown, the workflows, and this justfile: ziglint (rules and fmt), nix fmt, oxfmt, actionlint, zizmor, and just --fmt")]
[group("lint")]
lint:
    ziglint
    ziglint fmt --check src docs/examples build.zig
    nix fmt -- --ci
    oxfmt --check {{ markdown }}
    actionlint
    zizmor .
    just --fmt --check

[doc("Format everything lint checks")]
[group("lint")]
fmt:
    ziglint fmt src docs/examples build.zig
    nix fmt
    oxfmt {{ markdown }}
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

[doc("Everything CI runs: the tests, lint, and the site build")]
[group("ci")]
ci: test bench-smoke lint doc

[doc("Build the site into zig-out/site/time/: the guide (Zola, from docs/) and the API reference (docgen JSON, rendered by the theme's api.html) under api/. The router in baskingspot/site serves /time/... from it")]
[group("docs")]
doc: api
    baskingspot-docs build time

[doc("Edit the guide with live reload (http://127.0.0.1:1111), API reference included")]
[group("docs")]
guide: api
    baskingspot-docs serve time

# The API reference data. docgen comes from the baskingspot flake's docs shell,
# so this is not a Zig build dependency.
[private]
api:
    docgen --root src/root.zig --title time --repo-url https://github.com/baskingspot/time --rev main --format json --out docs/data

[doc("Deploy the rendered docs to Cloudflare as an assets-only Worker (config in wrangler.jsonc). Needs CLOUDFLARE_API_TOKEN in the environment, plus CLOUDFLARE_ACCOUNT_ID if the token can see more than one account")]
[group("docs")]
doc-deploy: doc
    wrangler deploy
