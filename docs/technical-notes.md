# Technical Notes

### Genie Presets and the Task Runner

The `@dashkite/genie-coffee` package is designed as a **Genie Preset**. In the Genie task runner ecosystem, presets act as highly cohesive, modular plugins that encapsulate configuration, dependencies, and complex task orchestration. Rather than expecting developers to manually wire together transpilers, linters, and testing frameworks in every project, a preset bundles these capabilities into a single, importable unit. 

When a developer initializes the preset within their `genie.yml` or Genie script, the preset automatically extends the environment with its specific task logic. This architectural approach promotes immense reusability and ensures that build logic remains consistent across the entire software portfolio.

### Lifecycle Composition

A key convention within the Genie ecosystem is that domain-specific tools register their specialized tasks as dependencies of generalized, higher-level lifecycle tasks. 

For instance, this preset registers the specific `coffee:build` task with the generalized `build` task. Similarly, it hooks `coffee:lint` into the higher-level `lint` lifecycle task (`Genie.on "lint", "coffee:lint"`), allowing multiple linters to run in concert, and registers the `coffee:test` command with the higher-level `test` command.

This convention enables deep composition. A single project might utilize multiple presets simultaneously. You could imagine a web application where the `genie-coffee` preset compiles CoffeeScript into JavaScript, a Pug preset compiles templates into HTML, and a YAML preset compiles configurations into JSON. Because each preset registers its specialized build tasks to the generalized `build` command, invoking `npx genie build` orchestrates the entire complex transpilation pipeline seamlessly, without the developer needing to coordinate the individual compilers. Likewise, invoking `npx genie test` will execute tests from any preset that registered to the `test` lifecycle.

### Masonry pipelines

The preset relies on Masonry (`@dashkite/masonry`) to create the underlying asset compilation pipelines. Masonry provides a declarative way to define asset transformations, such as reading files from disk, running the CoffeeScript transpiler via `@dashkite/masonry-coffee`, and intelligently changing file extensions.

### Target configurations

Target configurations are resolved via `@dashkite/masonry-targets`. The default configuration supports both Node.js and browser targets out-of-the-box, providing necessary isolation between client-side assets and standard Node modules or tests.

### ESLint configuration

The embedded linting task invokes a custom ESLint configuration carefully tailored for CoffeeScript development. It intentionally suppresses certain rules, like `max-lines`, because the transpilation process can occasionally generate disproportionately lengthy output from otherwise concise source files. Similarly, structural idioms in CoffeeScript—like mixins and classes—can cause inflated token counts in the generated JavaScript, necessitating these adjusted linting thresholds.

### Custom Lint Rules and Behavior Registry

To enforce syntactic DashKite coding guidelines that cannot be easily caught by standard ESLint parsers (which analyze the generated JavaScript AST), `genie-coffee` utilizes a compiler-backed Behavior Registry engine (`src/helpers/rules/`). Rules are declared in `src/helpers/lint-rules.yaml`.

When defining a rule in `src/helpers/lint-rules.yaml`:
- `id`: A unique, kebab-case identifier for the rule (e.g., `single-quotes`, `redundant-return-await`).
- `message`: The descriptive warning message to output.
- `severity`: Standard ESLint severity mapping (1 for warning, 2 for error).
- `condition`: Maps to an atomic condition behavior registered under `src/helpers/rules/conditions/` (e.g., `single-quotes: true`, `redundant-return-await: true`).
- `action` (optional): If the violation can be deterministically resolved, maps to an atomic action behavior registered under `src/helpers/rules/actions/` (e.g., `splice`, `trim-whitespace`, or `double-quotes`).

Rules lacking an `action` block are considered non-deterministic and are routed to semantic audit remediation during `coffee:audit:fix`.

### Semantic Audit Rules and Lint Guideline Matching

For subjective, complex structural DashKite coding guidelines (e.g., "avoid superfluous defensive checks"), as well as unfixable lint violations (such as `postfix-return`, `c-style-execution`, and `line-length`), `genie-coffee` implements a semantic auditing and remediation phase powered by an embedded generative language model.

Rules are defined in `src/helpers/audit-rules.yaml`:
- `title`: A succinct name for the guideline.
- `description`: A thorough, prompt-engineered explanation of the anti-pattern, including context on why it violates the guidelines and what valid alternatives look like.
- `codes` (optional): An array of associated lint issue codes (e.g., `[ "postfix-return" ]`, `[ "c-style-execution" ]`, `[ "line-length" ]`). During `coffee:audit:fix`, `auditFixSource` indexes these codes to inject the corresponding `<guideline>` directly into the diagnostic XML nodes sent to the language model.

### Task Output Caching

To optimize the execution speed of continuous alignment loops and LLM-driven semantic tasks, `genie-coffee` implements a robust output caching combinator (`src/helpers/cached.coffee`). 

Instead of caching mere boolean success states, the caching combinator evaluates the `mtime` of the source file and serializes structured output state (like diagnostic XML block strings and associated metadata arrays) directly into a `.json` cache marker file stored in `.genie/coffee/<task_name>/`. 

When a subsequent run evaluates an unmodified file, the combinator bypasses CPU-heavy execution (such as LLM generation or AST parsing) entirely, and seamlessly deserializes the cached output state back into the pipeline context. This mechanism enables downstream combinators (like `report` or `fix`) to perform their duties statelessly, oblivious to whether the data was freshly generated or loaded from the cache.

### State-Driven Convergence Loop (`audit:fix`)

While deterministic syntactic violations are auto-fixed via regex patterns in `fix.coffee`, architectural guidelines and complex lint warnings (such as function arity `max-params`, function length, contract boundaries, abbreviation expansion, and combinator decomposition) require semantic reasoning to resolve.

Earlier approaches attempted to batch all detected issues on a file into a single prompt. In practice, however, resolving one issue frequently invalidates line numbers, shifts AST coordinates, or refactors a single file into multiple decomposed files, leading to severe prompt-code drift across turns.

To eliminate this fragility, `coffee:audit:fix` uses a **fixed-point convergence loop that treats the repository working tree as the authoritative state machine**:
1. **Prerequisite Lint Fix**: Runs `coffee:lint:fix` to clear deterministic regex substitutions up front.
2. **Authoritative Git Tree State Hashing**: Evaluates the repository state using `git write-tree` through a temporary, isolated `GIT_INDEX_FILE`. This captures all modified, created, and deleted files at near-zero latency while automatically honoring `.gitignore` rules and leaving the developer's working index completely untouched.
3. **Staged Traversal & Scoped Remediation**: Traverses rules stage-by-stage across all target files (`syntactic` $\to$ `structural` $\to$ `contract` $\to$ `semantic`). Simpler syntactic and structural violations are resolved repository-wide before advancing to complex contract and semantic stages. Each rule explicitly declares a `scope` (`file` vs. `project`), granting surgical containment for local fixes or repository-wide caller refactoring authority for cross-cutting issues.
4. **Dynamic Re-globbing & Decomposition Handling**: If an agent decomposes `module.coffee` into `module.coffee` + `helper.coffee`, updates callers across the repository, or removes obsolete files via `npx rm-repo-file`, the loop computes a new repository state hash, recycles the warm audit stream, and restarts traversal from scratch over the freshly globbed target list.
5. **Convergence Termination Conditions**:
   - **(a) Clean Pass**: All target files pass all architectural rules with 0 violations.
   - **(b1) Zero-Delta Quiescence**: The fix produced no disk modification (`newHash == prevHash`), halting safely and reporting the unresolvable issue to the console for developer review.
   - **(b2) Cyclic Quiescence**: The repository returned to an earlier tree state (`seenHashes.has(newHash)`), detecting an oscillating conflict between rules and halting cleanly.
   - **(c) Safety Budgets**: Halts once all configured criteria are met (cumulative tokens `coffee.audit.max.tokens`, fix passes `coffee.audit.max.iterations`, and elapsed duration `coffee.audit.max.duration`). By default, all three thresholds must be reached (`duration: 15min`, `tokens: 500k`, `iterations: 30`). When any threshold is explicitly configured in `options`, the default cap trio is completely overridden: unspecified thresholds are initialized to zero (trivially satisfied), so only the explicitly specified threshold(s) govern termination.

#### Component Decomposition & Encapsulated State

The audit and remediation system is structured into cleanly bounded components avoiding compound property names:
* **`AuditOrchestrator` (`src/helpers/audit-orchestrator.coffee`)**: Controls the top-level convergence loop, tracking wall-clock duration (`max.duration`), repository state hashes (`seen`, `state`), and maximum remediation passes (`max.iterations`).
* **`AuditChecker` (`src/helpers/audit-checker.coffee`)**: Manages the domain search space ($\text{files} \times \text{rules}$). Evaluates code via `AuditClient` and provides `findViolation` (for single-issue short-circuiting) and `findAllViolations` (for comprehensive audits).
* **`AuditClient` (`src/helpers/audit-client.coffee`)**: Long-lived client facade managing run-level `tokens`, `turns`, and `budget` (`max.tokens`). Manages ephemeral `AuditSession` instances and triggers recycling when session watermarks (`session.max.turns`, `session.max.tokens`) are crossed.
* **`AuditSession` (`src/helpers/audit-session.coffee`)**: Encapsulates a single OS child process running `agy stream-json`. Owns the child process handle, NDJSON stream parser, and process-local `tokens` and `turns`.
* **`AuditFixer` (`src/helpers/audit-fixer.coffee`)**: Encapsulates surgical remediation via `agy --agent audit-fix --mode accept-edits --output-format json`, verifying disk content, applying fallback code extraction, extracting forensic error details from session transcripts when commands are denied, and tracking token usage.

### Safe Headless Execution and Preemptive Tool Guardrails

Both `coffee:audit` and `coffee:audit:fix` delegate generative reasoning to `agy`, the Antigravity CLI, running in non-interactive print mode (`agy --print`).

#### The Problem of Headless Command Denials and False Quiescence

When `agy` is launched in automated, headless contexts (such as CI runners, background task loops, or parent Node.js subprocesses via `execa`), there is no interactive TTY to solicit user approval. In such environments, any tool invocation requiring an unapproved permission check fails immediately:

```text
permission check failed for unsandboxed "COMMAND": user denied permission to run command
```

When this occurs in `agy` under `--mode accept-edits --print`, Antigravity CLI halts the session and exits with status code `0`. Because `agy` exited `0`, `AuditFixer` saw no child process crash and no disk modification, causing `AuditOrchestrator` to compare Git hashes, detect no delta (`newHash == oldHash`), and misclassify the abort as "Zero-Delta Quiescence."

#### The Preemptive Alternatives Matrix

LLMs are goal-driven: if a sub-task arises (such as measuring line lengths, inspecting syntax, or testing a hypothesis) and no explicit, sanctioned pathway is specified, the model will inevitably fall back to native shell commands (`node -e`, `python3 -c`, `coffee -e`, `find`, `rm`).

To preempt these unapproved requests, both the `audit-fix` agent profile and the fix prompt provide a comprehensive mapping of intents to sanctioned tools:

| Intent | Prohibited Shell Fallback | Mandatory Sanctioned Alternative |
| :--- | :--- | :--- |
| **Inspect Code & Line Lengths** | `node -e`, `python3 -c`, `head`, `tail`, `cat` | Use `view_file` (with StartLine/EndLine). Coordinates are already pre-computed. |
| **Edit & Refactor Code** | `sed`, `awk`, inline shell scripts | Use `replace_file_content` or `write_to_file`. |
| **Delete Superseded Files** | `rm`, `rm -rf`, `unlink` | Use `npx rm-repo-file <path>`. |
| **Search Repository Code** | `find`, recursive `grep`, `locate` | Use `git grep "<term>"` or `view_file`. |
| **Check Git Status & Diffs** | Bespoke diff scripts | Use `git status` or `git diff <file>`. |
| **Verify Fix & Check Regressions** | Ad-hoc run scripts, node runners | Use `pnpm test`. |
| **Audit & Lint Recursion** | `genie audit`, `genie lint` | Forbidden. Rely strictly on `pnpm test`. |

#### Forensic Transcript Extraction and Transparent Reporting

To ensure that unapproved tool attempts or sandbox denials never silently mask as quiescence:
1. `AuditFixer` runs `agy` with `--output-format json`, capturing `conversation_id`, `denied_actions`, `response`, and `usage.total_tokens`.
2. If `denied_actions` is non-empty, or if no disk modification occurred and no `<fixed_code>` was extracted, `AuditFixer` reads the session's `transcript.jsonl` from `~/.gemini/antigravity-cli/brain/<conversation_id>/.system_generated/logs/transcript.jsonl`.
3. It parses the exact denied command (e.g. `npx coffee -b -e '...'` or `python3 -c '...'`) and throws a detailed `Error`.
4. `AuditOrchestrator` catches the error, logs the exact command attempted along with corrective guidance, and records `exitReason = "fix-error"`, providing complete operational visibility.

