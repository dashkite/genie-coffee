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

### Semantic Audit Remediation (`audit:fix`)

While deterministic syntactic violations are auto-fixed via regex patterns in `fix.coffee`, architectural guidelines and complex lint warnings (such as function arity `max-params`, function length, contract boundaries, abbreviation expansion, and combinator decomposition) require semantic reasoning to resolve.

To ensure deterministic fixes are handled prior to invoking the language model, `coffee:audit:fix` declares `coffee:lint:fix` and `coffee:lint` as prerequisite dependencies. When invoked:
1. `coffee:lint:fix` applies all regex substitutions across target files.
2. `coffee:lint` re-evaluates the targets and refreshes the `.genie/coffee/lint` task cache with only the remaining unfixable lint violations (such as high function arity `max-params`).
3. For each file, `auditFix` aggregates semantic audit issues (from `.genie/coffee/audit` or `checkSemanticRules`) with any remaining unfixable lint diagnostics. Files with zero violations are bypassed immediately.
4. For each file with detected issues, it constructs an alignment prompt containing the serialized XML diagnostics and the raw source code.
5. It invokes `agy` in non-interactive print mode (`--print`) with explicit output boundaries (`<fixed_code>`), instructing the model to rewrite the CoffeeScript source to resolve all violations while preserving functional contracts and adhering to DashKite formatting rules.
6. The extracted compliant code overwrites the source file on disk, and the corresponding `.genie/coffee/audit` and `.genie/coffee/lint` cache markers are purged so subsequent verification passes re-evaluate the modified source.

### Safe Headless Execution and Permission Management

Both `coffee:audit` and `coffee:audit:fix` delegate generative reasoning to `agy`, the Antigravity CLI, running in non-interactive print mode (`agy --print`).

#### The Problem with Permission Bypass Flags

When `agy` is launched interactively in a terminal, it prompts the user whenever a tool requires permission (such as running shell commands via `run_command` or modifying files). However, in automated, headless contexts (such as CI runners, background task loops, or parent Node.js subprocesses via `execa`), there is no interactive TTY to solicit user approval. In such headless environments, any tool invocation requiring permission check fails immediately unless pre-approved.

Previously, `--dangerously-skip-permissions` was sometimes used to prevent headless processes from blocking. However, relying on `--dangerously-skip-permissions` introduces severe operational risks:
- It disables all permission safeguards, allowing an autonomous agent to execute arbitrary shell commands or overwrite unintended files.
- It masks prompt engineering defects where the agent is mistakenly instructed to perform multi-step workflows instead of a single, well-scoped transformation.

#### Pure In-Memory Static Refactoring

Analysis of the `coffee:audit` and `coffee:audit:fix` tasks revealed that **the embedded language model does not require any tool execution whatsoever**:
- **Node handles all system interactions**: The Node runtime in `genie-coffee` orchestrates file discovery, reads source files from disk, performs AST parsing and composite source-map translation, manages cache markers, diffs output, and safely writes refactored code back to disk.
- **The model performs pure text transformation**: In `coffee:audit`, the model takes source code and returns structured XML diagnostics. In `coffee:audit:fix`, the model takes source code plus XML diagnostics and returns compliant CoffeeScript within `<fixed_code>` tags.

Earlier prompts inadvertently included workflow directives (such as *"resume your original plan and proceed with your intended workflow (e.g., running tests)"*), which prompted the model to invoke `run_command` to execute test suites or search utilities like `find`.

By eliminating workflow continuation instructions and enforcing explicit negative constraints at both the prompt header and footer:
```
Do NOT call any tools or execute shell commands. Perform only in-memory static refactoring of the provided code.
Output ONLY the complete updated CoffeeScript source code enclosed in <fixed_code> and </fixed_code> tags.
Do NOT call any tools, run tests, or include conversational preamble, markdown backticks, or explanations outside the tags.
```

The language model operates strictly as a zero-tool text transformer. As a result, `agy --print` runs reliably and safely under standard default permissions without triggering permission prompts, completely eliminating the need for `--dangerously-skip-permissions`.
