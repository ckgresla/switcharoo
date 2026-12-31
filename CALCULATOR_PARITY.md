# Calculator coverage

The launcher uses SoulverCore 3.5.1 for natural language, Culori 4.0.2 for CSS colors and Math.js for extended functions and graphs. The worker runs separately from the window. Rate lookups run outside the worker. The short local time for `now` comes directly from the system clock and refreshes on minute boundaries.

| Try | Result or action |
| --- | --- |
| `now` | Local time in the input row |
| `18% of 240` | 43.2 |
| `(1GB per second) in Mb` | 8,000 Mbit/s |
| `100 USD in EUR` | A dated quote or an explicit error |
| `6 times 7` | 42 |
| `15% tip on $80` | $92.00 including the tip |
| `max(2 hours 30 min, 200 min)` | 3 hours 20 min |
| `solve 2x + 3 = 11` | x = 4 |
| `x² - 5x + 6 = 0` | x = 2 or 3 |
| `255 to base 7` | 513 |
| `c4 to hz` | 261.6255653006 Hz |
| `#336699` | Color swatch and alternate formats |

Return copies the answer. ⌘Return inserts it in the previous app. ⌥⌘C copies the unformatted result and ⇧⌥⌘C includes the question. Only settled results for the current query can be submitted. The graph editor supports up to six explicit functions, implicit relations in x and y, sliders for single-letter parameters, pan and zoom. History and calculator-specific preferences have been removed. Old history files are left untouched.

## What is verified

`./test-calculator.sh` exercises 155 worker cases, including 10 captured Raycast comparisons, plus process reuse, deadlines, recovery and model interactions. `--workspace-checks` verifies the inline time, source filtering and URL and document routing.

[Raycast's calculator guide](https://manual.raycast.com/calculator) is a behavior reference. The fixture set cannot establish identical parsing and formatting for all locales and inputs. Weather, flight, stock and travel lookups open an embedded Google Search or Google Maps page after Return. Those results are web pages and cannot be used as operands. See [Google lookups](docs/REFERENCE.md#google-lookups). Currency availability depends on Google Finance. Historical rates are unsupported. Equation solving covers real linear and quadratic equations in x. Implicit plots sample a finite grid, so narrow features may require zooming. The graph editor supports single-letter parameters except e, x and y, with values from −10 through 10. The natural language grammar is in `Resources/calculator-phrases.js`, with SDK evaluation in `Sources/Calculator/SoulverCalculator.swift`.
