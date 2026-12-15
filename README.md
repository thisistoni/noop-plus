# Noop+

Your WHOOP strap, without the subscription. Recovery, sleep, strain and every reading behind them, straight from the strap to your iPhone.

**In the making.** The app works, the self-hosted sync server is next.

Built on the engine of [Noop](https://github.com/ryanbr/noop) by ryanbr and contributors, with a completely new app on top.

## Build it

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
scripts/build.sh              # simulator
scripts/phone.sh <phone id>   # your iPhone, after putting your team into Config/Local.xcconfig
```

## License

[PolyForm Noncommercial 1.0.0](LICENSE), like Noop itself. Not a medical device, and not affiliated with WHOOP.
