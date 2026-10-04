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
    advance: false
    max:
      iterations: 30
      tokens: 500000
      duration: 15 * 60 * 1000
    session:
      max:
        turns: 25
        tokens: 100000

export default defaults