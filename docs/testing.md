# Testing

The testing approach for `@dashkite/genie-coffee` leverages `@dashkite/amen` and `@dashkite/amen-console` to ensure the preset initializes correctly without errors.

The primary test suite focuses on importing the package and verifying its default export is accessible. Because this library orchestrates other build tools, extensive unit testing of individual functions is deferred in favor of integration validation within the Genie pipeline.

To execute the tests for the preset itself, you invoke the internal test script:

```bash
pnpm test
```

Which executes `scripts/test` under the hood.

### Test Suites and Targeting

The test suite leverages `@dashkite/amen` tag targeting:

- **Standard & Lint Suites (`#standard`, `#lint`)**: Executed by default when running `pnpm test`. Validates preset initialization, custom lint condition behaviors, AST traversal, composite source-map translation, and deterministic auto-fix behavior actions (`double-quotes`, `splice`).
- **Semantic Audit Suite (`#audit`)**: Validates LLM-backed architectural audit rules and automated remediation (`checkSemanticRules` and `auditFixSource`), exercising `agy --print` in safe headless mode without permission bypasses. Can be targeted explicitly via environment variable:

```bash
targets="#audit" pnpm test
```

However, an important capability of the preset is that it registers a `coffee:test` task and binds it to the higher-level Genie `test` lifecycle hook. This means that for any project consuming the `genie-coffee` preset, developers can trigger their compiled test suites using the standard command:

```bash
npx genie test
```

When invoked in a consumer project, Genie runs the `coffee:test` task, which typically executes the compiled test file at `build/node/test/index.js` using Node.js with source map support enabled.
