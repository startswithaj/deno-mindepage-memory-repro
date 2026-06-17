# deno `minimumDependencyAge` startup memory

`deno run` uses ~800MB RSS when `minimumDependencyAge` is enabled, vs ~70MB without it.

## Cause

The age check needs npm publish dates (the `time` field), which only exist in the **full**
npm packument. For `drizzle-orm` the full packument is ~100MB (vs ~2MB for the abbreviated
install manifest). Deno caches that ~100MB `registry.json` and parses it on every `deno run`.

The ~100MB of compact JSON deserializes into ~800MB RSS because parsing expands text into heap structs (3–6×), keeps several copies alive at once (raw bytes + serde `Value` + typed structs), and the allocator retains that peak instead of returning it to the OS.

## Deno source (v2.8.2, commit `085be0b`)

When `minimumDependencyAge` is set, `needs_full_packument` is true, so Deno requests the
**full** packument instead of the abbreviated install manifest — `cli/factory.rs:571-585`:

```rust
let needs_full_packument = resolver_factory
  .minimum_dependency_age_config()
  .ok()
  .and_then(|c| c.age.as_ref().and_then(|d| d.into_option()))
  .is_some();
// ...
if needs_full_packument {
  NpmPackumentFormat::Full
} else {
  NpmPackumentFormat::Abbreviated
}
```

The abbreviated `Accept` header is only sent for `Abbreviated`; `Full` omits it, so the
registry returns the ~100MB packument — `cli/npm.rs:142-156`:

```rust
if self.packument_format == NpmPackumentFormat::Abbreviated {
  // Not used when minimumDependencyAge is configured, because the
  // abbreviated format omits the `time` field needed for date filtering.
  headers.insert(
    http::header::ACCEPT,
    http::header::HeaderValue::from_static(
      "application/vnd.npm.install-v1+json; q=1.0, application/json; q=0.8, */*",
    ),
  );
}
```

The full packument is cached as `registry.json` and reloaded/deserialized on every run.
A cached abbreviated entry is even re-fetched as full when the setting is on —
`libs/npm_cache/registry_info.rs:246` (`NpmPackumentFormat` enum: `libs/npm_cache/lib.rs:73-77`):

```rust
if downloader.packument_format == NpmPackumentFormat::Full
  && cached_info.info.time.is_empty()
  && !cached_info.info.versions.is_empty()
{
  // ... re-fetch the full packument.
}
```

## Run

With Docker (only Docker required; pins deno 2.8.2, GNU `time`, and `curl`):

```
docker build -t deno-mindepage-repro .
docker run --rm deno-mindepage-repro        # or append 1|2|3 for a single case
```

Or directly on the host (requires `deno`, GNU `time`, and `curl`):

```
bash repro.sh                               # or bash repro.sh 1|2|3 for a single case
```

Or just open the GitHub Actions run (deno 2.8.2, ubuntu-latest); the log is the report.

## What the log shows

- npm packument sizes for `drizzle-orm` (full vs abbreviated).
- **CASE 1 — issue:** `minimumDependencyAge` in `deno.json` → cached `registry.json` ~100MB → `deno run` ~800MB.
- **CASE 2 — baseline:** no setting → cached `registry.json` ~2MB → `deno run` ~70MB.
- **CASE 3 — workaround:** set the age check, then purge the cached metadata, then run without it:
  1. `deno install --minimum-dependency-age=P14D` (vets versions, pins `deno.lock`) → `registry.json` ~100MB.
  2. `deno run` before purge → ~800MB (the cached full packument is reparsed).
  3. delete `registry.json` (keep package tarballs and `deno.lock`).
  4. `deno run` → ~70MB. With the 100MB file gone, the run resolves from the pinned `deno.lock`
     (and cached tarballs); it re-fetches only the ~2MB abbreviated manifest if any registry
     metadata is still needed (otherwise it fetches nothing). Versions stay pinned by `deno.lock`.

I can see in `NpmRegistryDir::load_package_info` (`libs/npm_cache/lib.rs:328-334`) that the cached
file is read and `serde_json::from_slice`'d on every run, and in `registry_info.rs:245-254` that
whatever is cached is returned as-is — there is no branch that skips a cached *full* packument when
the current run only needs the abbreviated one. So as long as the 100MB file exists it is reparsed
every run, even with the setting off — which is why purging it brings RSS back to baseline.
