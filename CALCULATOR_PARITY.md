# Calculator coverage

The launcher uses SoulverCore 3.5.1 for natural language, Culori 4.0.2 for CSS colors and Math.js for graph evaluation. The worker runs separately from the window. Rate lookups run outside the worker. The short local time for `now` comes directly from the system clock and refreshes on minute boundaries.

| Try | Result or action |
| --- | --- |
| `now` | Local time in the input row |
| `18% of 240` | 43.2 |
| `(1GB per second) in Mb` | 8,000 Mbit/s |
| `100 USD in EUR` | A dated quote or an explicit error |
| `#336699` | Color swatch and alternate formats |

Return copies the answer. ⌘Return inserts it in the previous app. ⌥⌘C copies the unformatted result and ⇧⌥⌘C includes the question. Only settled results for the current query can be submitted. The graph editor supports up to six explicit functions, one parameter, pan and zoom. History and calculator-specific preferences have been removed. Old history files are left untouched.

## What is verified

`./test-calculator.sh` exercises 90 worker cases, including 10 captured Raycast comparisons, plus process reuse, deadlines, recovery and model interactions. `--workspace-checks` verifies the inline time, source filtering and URL and document routing.

[Raycast's calculator guide](https://manual.raycast.com/calculator) is a behavior reference. The fixture set cannot establish identical parsing and formatting for all locales and inputs. Weather, flight, stock and travel lookups are outside this implementation. Currency availability depends on Google Finance. Historical rates, implicit plots and arbitrary sliders are unsupported.
