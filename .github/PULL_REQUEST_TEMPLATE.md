## What changed and why

## Checks

<!-- Name each check you ran and what it printed, such as "make test: 1,499 tests passed"
     and "make suites: all gates pass". CONTRIBUTING.md, "What a pull request needs",
     lists the extra checks for each area. CI runs make test (less three timed tests) and make suites; it has
     no on-device model, so live evals and most of make e2e are yours to run. -->

## Before you ask for review

- [ ] A change to what the model sees or what the agent answers sits behind a `HarnessFeatures` switch that is off by default, with a pre-registered experiment.
- [ ] No test or measure eval case was read to write this, or turned into a recipe, prompt, example, unit test or rule.
- [ ] No golden data file was regenerated to make a test pass.
- [ ] `shell/windfall.zsh` and its copy in `Sources/WindfallCLI/ShellScript.swift` are identical.
- [ ] No run trace, home folder path, account name or other personal data is in the diff.
