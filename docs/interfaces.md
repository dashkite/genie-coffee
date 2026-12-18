# Genie Coffee Interfaces

This document defines the architectural boundaries for `@dashkite/genie-coffee`.
For task specifications and helper descriptions, read [Reference](reference.md) and [README](../README.md).

## Public Interface

The public interface exposes the root Genie preset initializer (`@dashkite/genie-coffee`), the Genie tasks and lifecycle hooks it registers, the `coffee` configuration namespace in `genie.yaml`, and the `"./*"` wildcard subpath modules mapped to `./build/src/*.js` in `package.json`.
Callers and external configuration inputs at this boundary are untrusted.
Public entry points MUST validate preconditions and fail fast on contract violations.

- **Root Preset Export (`@dashkite/genie-coffee` via `src/index.coffee`)**:
  - [`default`](reference.md#default): Preset initializer invoked by the Genie preset loader with the `Genie` host API. Resolves target definitions via `Options.get(Genie)` and registers CoffeeScript compilation, cleanup, and Node.js test execution tasks.
- **Genie Tasks & Lifecycle Hooks**:
  - [`coffee:build`](reference.md#coffeebuild): Runs `coffee:clean` as a prerequisite, expands target globs via `@dashkite/masonry-targets`, reads `.coffee` sources via `@dashkite/masonry`, transpiles them with `@dashkite/masonry-coffee`, assigns `.js` extensions, and writes outputs to `build/<preset>`. Hooked into Genie's `build` lifecycle via `Genie.on("build", "coffee:build")`.
  - [`coffee`](reference.md#coffee): Task alias for `coffee:build`.
  - [`coffee:clean`](reference.md#coffeeclean): Delegates build output cleanup to Genie's `clean` task.
  - [`coffee:test`](reference.md#coffeetest): Runs `build` as a prerequisite and, when `build/node/test/index.js` exists, executes Node.js with `--enable-source-maps`, `--trace-warnings`, and `--unhandled-rejections=strict`. Hooked into Genie's `test` lifecycle via `Genie.on("test", "coffee:test")`.
- **Configuration Surface (`genie.yaml` `coffee` block)**:
  - Configures `targets` as either an array of built-in target names (`["node"]`, `["browser"]`, or both) or an explicit target-to-glob map overriding `src/helpers/defaults.coffee`.
- **Wildcard Subpath Exports (`@dashkite/genie-coffee/*` -> `./build/src/*.js`)**:
  - Because `package.json` declares `"./*": "./build/src/*.js"`, external consumers may also import compiled helper and rule-engine modules directly under `@dashkite/genie-coffee/helpers/*`, including [`Options.get`](reference.md#optionsget) (`@dashkite/genie-coffee/helpers/options`), `@dashkite/genie-coffee/helpers/defaults`, `@dashkite/genie-coffee/helpers/index`, and `@dashkite/genie-coffee/helpers/rules/*`.

## Internal Interfaces

Internal interfaces represent cross-module boundaries within `src/helpers/` consumed by `src/index.coffee`, sibling rule modules, and unit tests.
Internal callers at these boundaries are trusted, assume boundary contracts are satisfied, and MUST NOT duplicate defensive runtime guards (whereas external callers importing these modules through `@dashkite/genie-coffee/helpers/*` cross the public subpath boundary above).

- **Configuration & Shell Helpers (`src/helpers/*`)**:
  - `defaults` (`src/helpers/defaults.coffee`, default export): Default `node` and `browser` CoffeeScript target glob definitions.
  - [`Options.get`](reference.md#optionsget) (`src/helpers/options.coffee`, default export `Options`): Merges `Genie.get("coffee")` over `defaults` and expands shorthand target name arrays into target glob maps.
  - `exists` and `sh` (`src/helpers/index.coffee`): Async file-existence check and shell command spawner rejecting on non-zero exit codes.
- **Deterministic CoffeeScript Rule & Auto-Fix Engine (`src/helpers/rules/*`)**:
  - `Conditions`, `Actions`, `evaluate`, `fix`, `resolveAndApplyEdits`, and `prepareContext` (`src/helpers/rules/index.coffee` and `src/helpers/rules/runner.coffee`): Tokenizes and parses CoffeeScript source into a rule evaluation context, evaluates declarative condition behaviors, resolves non-overlapping text edits right-to-left, and iterates multi-pass deterministic fixes.
  - `walkAST` (`src/helpers/rules/ast.coffee`, named and default object export): Recursive CoffeeScript AST node visitor.
  - `getRaw` and `consumeTrailingWhitespace` (`src/helpers/rules/tokens.coffee`, named and default object export): Token slice and same-line trailing whitespace range utilities.
  - `Conditions` and `dictionary` (`src/helpers/rules/conditions/index.coffee`, named and default export) backed by `register`, `add`, `get`, and `dictionary` (`src/helpers/rules/conditions/registry.coffee`), along with exported condition helpers `condition` and `SYNC_FS_METHODS` (`src/helpers/rules/conditions/avoid-sync-fs.coffee`) and `condition` and `getTailExpressions` (`src/helpers/rules/conditions/redundant-return-await.coffee`).
  - `Actions` and `dictionary` (`src/helpers/rules/actions/index.coffee`, named and default export) backed by `register`, `add`, `get`, and `dictionary` (`src/helpers/rules/actions/registry.coffee`), along with exported action helpers `action` and `convertSingleToDouble` (`src/helpers/rules/actions/double-quotes.coffee`).

## Boundary Evolution

Boundaries remain fluid during active development.
Authors MAY adjust public and internal boundaries provided they update the Contract Triad in lockstep:
1. Update Code: Add precondition validation when promoting an interface to public, or remove redundant defensive guards when demoting an interface to internal.
2. Update Tests: Add or update boundary rejection tests and postcondition assertions in `test/index.coffee`.
3. Update Documentation: Update both `docs/interfaces.md` and `docs/reference.md`.
