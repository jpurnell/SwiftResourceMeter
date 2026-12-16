# SwiftResourceMeter

Measure one operation's peak memory (and time) in a fresh process, the same way on macOS and Linux, and compare it with a
declared resource budget. It reports; it does not regulate.

**Status: scaffolded and planned. Nothing is built.** The plan is `project/master_plan.md` in the private companion repository,
`SwiftResourceMeter-project`. It is deliberately provisional: the first instance of the idea is being built inside another
package, and this one is designed from what that teaches.

## Requirements

- Swift 6.2, Swift 6 language mode. macOS 14, iOS 17, visionOS 1, Linux.

## Building and testing

```bash
swift build
swift test
```

After cloning, run `./scripts/bootstrap.sh` once to enable the commit hooks.

## License

MIT, see [LICENSE](LICENSE).
