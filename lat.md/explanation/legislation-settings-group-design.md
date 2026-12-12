---
lat:
  mode: explanation
---

# Design notes for the Legislation settings group

[[lib/sway/settings/legislation.rb]] groups pipeline paths, PDF extraction settings and the optional [[pipeline-request-traffic#Private HTTP proxy]].

## Why env_prefix is empty

The group uses bare environment names because the pipeline owns settings with several prefixes. The paths and proxy share the legislation prefix, while the extractor URL and Tesseract directory retain their own names.

## Why every attribute defaults to nil

Defaults are the one real decision in this group, and every attribute here defaults to `nil` — none of them is `required` — which differs from every other settings group.

The root's real default today is a path built at run time from `Rails.root`, not a fixed string, and each stage's real "default" is "fall back to the root." Neither is a value this class can hold. Declaring a literal default here, or marking the attribute required (which would then raise for every environment that legitimately leaves it unset — every environment but production, for `legislation_root`), would either duplicate that rule or break it. `Legislation::Paths` is the one place that turns a nil attribute into an actual path, exactly as it did before this class existed.

`tessdata_prefix` carries the same nil default for a different reason: `TESSDATA_PREFIX` is set in `.dockerdev/Dockerfile` and on the host extractor service while production Rails containers set `PDF_EXTRACTOR_URL`, and making `tessdata_prefix` required at boot would stop a development machine or production container without local tesseract from starting at all. When local extraction runs without `PDF_EXTRACTOR_URL`, `MupdfExtractor.preflight!` already fails loudly, with three distinct messages naming the cause, the moment OCR is actually attempted — that check is unchanged by this class.
