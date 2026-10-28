# Vendored crates

Copies of crates from crates.io with a small change Somme needs. The root
`Cargo.toml` points at them under `[patch.crates-io]`.

## gpui-component 0.7.3

From crates.io, as published. Changes, each marked with a `Somme:` comment:

- `src/setting/settings.rs`, `render_active_page`: a group picked in the
  settings sidebar shows alone, instead of the whole page scrolled to it.
  While a search is on, all matching groups show as before.
- `src/setting/group.rs`, `render`: a group's heading is in full color,
  semibold and a size up, so it leads its rows. Its caption is muted, with
  1.5 line height and at most 720 px wide.
- `src/setting/item.rs`, `render_item`: a row's name is medium weight, a step
  above its caption, and the caption has 1.5 line height.

When gpui-kit is upgraded, copy the new `gpui-component` from
`~/.cargo/registry/src/*/gpui-component-<version>`, put the change back, and
update the version here. If gpui-kit gains this behavior itself, delete the copy
and the `[patch.crates-io]` entry.
