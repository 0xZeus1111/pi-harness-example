# Named criteria and test evidence

This optional example uses shape, marker, and color tokens. It has no runtime dependency
beyond Node and does not update the project's verification matrix.

Run from the root with `node docs/examples/acceptance-evidence/verify-example.mjs`.
The standalone row in `checks.tsv.example` has a literal tab separator and no cache mode.
The owner can choose to add it to their matrix and set `EVIDENCE_REPORT` to a fresh,
project-produced normalized report. No automatic wiring is included. Invoke the script
directly to read its JSON; the harness normally keeps only PASS/FAIL.

Inputs are a local criteria list (stable IDs, text, and required level only) and normalized
CTRF. The four captured fixtures use Playwright 1.56.1 and Node 24.24.0. The original
reporter was from okproof 0.5.0, but reading these existing files does not require that
package or its CLI. Absolute paths and unrelated metadata were removed. This example looks
only for literal tagged IDs, a qualifying assertion, first-pass status and evidence
presence. It supports the fixtures' explicit E2 only; it does not check revisions,
report provenance, freshness, or assertion meaning, and does not implement a full
verification policy. Exit 0 = all criteria met; 1 = blocked; 2 = invalid or missing input.

| Case | Native runner exit | Example exit | Result |
|---|---:|---:|---|
| omission | 0 | 1 | shape met, marker untested |
| positive | 0 | 0 | both met |
| retry | 0 | 1 | color flaky: failure then retry success |
| first | 0 | 0 | color met on first pass |

The extra failed control is deliberately derived from normalized input to test the
evaluator, not a fifth captured run. The checked-in native attempts and normalized
reports came from genuine Playwright executions. For an optional native runner
reproduction, install exact Playwright in `reproduce/` with `npm install --ignore-scripts`,
then run `CASE=retry npx --no-install playwright test --reporter=json` in that directory;
substitute any of the four case names. No browser or network is used during tests. This
native command does not regenerate the normalized CTRF fixtures.

Source and attribution discussion: <https://github.com/earendil-works/pi/discussions/13429#discussioncomment-20663268>.
