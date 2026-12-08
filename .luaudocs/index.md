---
# https://vitepress.dev/reference/default-theme-home-page
layout: home

hero:
  name: "Flux"
  text: "Strictly typed reactive UI for Luau."
  tagline: Be lazy. Do more. Go fast.
  # image:
  #   src: /assets/img/logo.svg
  #   alt: Flux
  actions:
    - theme: brand
      text: Overview
      link: /guide/introduction
    - theme: alt
      text: Getting Started
      link: /guide/introduction/getting-started
    - theme: alt
      text: GitHub
      link: https://github.com/kohltastrophe/flux
---

## Be lazy <span>yet effective</span>

Flux leans on Luau's type checker so your editor does the heavy lifting. When you declare a `TextLabel` or `Frame`, you get autocomplete for every valid property, event, and expected type.

<img src="/autocomplete.min.svg" alt="Editor autocomplete for Flux: choosing the Frame class, completing the inherited Name property, and a red squiggle on an invalid property." style="display:block;width:100%;max-width:560px;margin:1.5rem auto;" />

## Do more <span>with less</span>

Every reactive node supports `__call` reads and **operator overloading**, while writable signals and motion nodes also support call-writing (`count(1)`). Call `count()` to read and `count(1)` to write. Arithmetic and string interpolation track dependencies automatically, so reactive expressions read like normal Luau (use explicit `count() == 0` or `count() < 5` reads in comparisons).

```luau
const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Flux = require(ReplicatedStorage.Flux)
const new = Flux.new

const count = Flux.signal(0)

new "ScreenGui" {
	Parent = playerGui,

	new "TextButton" {
		Size = UDim2.fromOffset(200, 50),
		Text = function() return `Clicks: {count()}` end,
		Activated = function() count(count() + 1) end,
	},
}
```

## Go fast <span>waste nothing</span>

Dormant computations sleep with zero subscriptions until something observes them. Active bindings batch updates once per frame and run in dependency order. If a computed value doesn't change, downstream bindings don't re-run.

<a href="https://github.com/kohltastrophe/luau-reactivity-benchmark"><img src="https://raw.githubusercontent.com/kohltastrophe/luau-reactivity-benchmark/assets/chart-small.svg" width="100%" alt="Luau reactivity benchmark"></a>
