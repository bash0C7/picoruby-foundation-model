# picoruby-foundation-model

A PicoRuby mrbgem that exposes Apple Intelligence (the on-device [Foundation Models](https://developer.apple.com/documentation/foundationmodels) framework) to Ruby on macOS and iOS.

```ruby
puts FoundationModel.generate("Write a haiku about Ruby.")
```

## Requirements

- macOS 26 or later, or iOS 26 or later, with Apple Intelligence enabled
- Swift 6.3 toolchain (`swift build`)
- A PicoRuby build targeting the full mruby VM (MicroRuby). mruby/c (femtoruby) is not supported.

## How it works

The gem is a thin three-layer bridge:

- `ext/FoundationModelMac/Sources/FoundationModelMac/FoundationModelMac.swift` — talks to the `FoundationModels` framework and exposes a plain C ABI (`fmm_availability_check`, `fmm_session_new`, `fmm_session_start`, `fmm_session_poll`, `fmm_session_free`) via Swift's `@c` attribute. `fmm_session_start` starts the model call as a Swift task and returns at once; `fmm_session_poll` returns the reply once it is ready.
- `src/foundation_model.c` — mruby C glue. It declares the C ABI above and marshals values between it and Ruby.
- `mrblib/foundation_model.rb` — the public `FoundationModel` module. `respond` and `choose` poll with `sleep_ms` until the reply arrives, so other mruby tasks keep running while the model answers.

At gem build time, `mrbgem.rake` runs `swift build -c release` to produce a static library and links it from the path `swift build --show-bin-path` reports.

## API

```ruby
# Send a prompt to the on-device model and return its reply as a String.
FoundationModel.generate(prompt)

# A session keeps the conversation: each reply sees the earlier turns.
session = FoundationModel::Session.new(instructions: "Answer in one short sentence.")
session.respond("My favorite color is green.")
session.respond("What is my favorite color?")

# Give up after timeout_ms; the generation is cancelled and the session stays usable.
session.respond(prompt, timeout_ms: 5000)

# Guided generation: a String value is a free-text field and its description,
# an Array value is the list of choices the field must take.
session.choose("Someone just waved at you.",
               { "say" => "a short reply", "mood" => ["happy", "sad", "surprised"] })
# => {"say" => "こんにちは。", "mood" => "happy"}

# Run it in a task to keep other work going while the model answers.
talk = Task.new { session.respond("Hello!") }
talk.status   # => :DORMANT once the reply is in
talk.value    # => the reply

# A session answers one call at a time. A call from another task waits until
# the current one is answered, then sends its prompt; timeout_ms counts from then.
```

Errors:

| Class | Raised when |
|---|---|
| `FoundationModel::UnavailableError` | Apple Intelligence is not available (`generate`, `Session.new`) |
| `FoundationModel::GenerationError` (a `RuntimeError`) | the model call fails |
| `FoundationModel::TimeoutError` (a `GenerationError`) | `timeout_ms` elapses before the reply |

## Try it

The `example/` directory builds a single self-contained binary against upstream
[picoruby/picoruby](https://github.com/picoruby/picoruby) with the gem from this
checkout. The sample `app.rb`
is embedded into the binary (via the `picoruby-foundation-model-example` gem) and the Swift
glue is statically linked, so the result is one file with no script and no
in-tree dylib to ship alongside:

```sh
cd example
rake build   # clones picoruby (first run); builds example/build/host/bin/picoruby-foundation-model-example
rake run     # runs the binary (app.rb is baked in)
```

The binary depends only on macOS system pieces (the Swift runtime in
`/usr/lib/swift` and the `FoundationModels` framework), so it runs on any
macOS 26 machine with Apple Intelligence — copy it elsewhere and it still works.

## Usage

Add the gem to your PicoRuby build configuration:

```ruby
conf.gem github: 'bash0C7/picoruby-foundation-model', branch: 'main'
```

That single line is all that is needed. The gem's `mrbgem.rake` builds the Swift
package and registers the static library with the build linker itself, so no
manual `conf.linker` setup is required.

### iOS

In an iOS cross build (`MRuby::CrossBuild`) the gem compiles only
`src/foundation_model.c` into `libmruby.a`; `mrbgem.rake` runs no `swift build`.
The app links the Swift glue by adding `ext/FoundationModelMac` as a local Swift
package, for example with XcodeGen:

```yaml
packages:
  FoundationModelMac:
    path: <gem checkout>/ext/FoundationModelMac
targets:
  App:
    dependencies:
      - package: FoundationModelMac
```

## License

MIT
