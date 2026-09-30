defaults =
  targets:
    node: [
      glob: [
        "src/**/*.coffee"
        "test/**/*.coffee"
      ]
    ]
    browser: [
      {
        glob: [
          "src/**/*.coffee"
          "test/client/**/*.coffee"
        ]
      }
      {
        preset: "node"
        glob: [
          "test/**/*.coffee"
          "!test/client/**/*.coffee"
        ]
      }
    ]
  audit:
    maxFixPasses: 30
    tokenBudget: 500000
    turnWatermark: 25
    tokenWatermark: 100000
    maxDuration: 15 * 60 * 1000

export default defaults