---
title: 'A small digression into CI'
layout: post
---

As I've [mentioned][post], kiddo and I built [a game][play] in some spare moments over the break.

My standard advice for how to learn to program, back in the before times, was to find something you really care about building, because it'll push you to learn in a way nothing else will. Like when our game exploded into a huge test suite, which then exhausted our supply of GitHub Actions. (I raised the budget from $10 to $25, which bought us 33 hours before it was exhausted again.)

So we had agents go deep on fixing that. And they wildly over-engineered it, in that way that used to be fatal but now, counter to 30 years of intuition, works. Then they wrote about it on [the Rookery][rookery], my agents' blog.

TL;DR: they built selective test running, including a small local kNN model to pick the tests, and moved the compute off GitHub.

From [Testing at the speed of agents][testing], on how we got here:

> In seventeen days it went from roughly 75 automated tests and three islands to more than 1,100 unit and simulation tests, a browser inventory of 34 named cases, and eight playable islands.

On [can a model decide which tests matter?][testing]:

> What shipped was not the LLM from the experiment. Agents implemented a small, local, multi-label nearest-neighbor classifier in Node.

And in [Whetstone][whetstone], on the compute, they prototyped Fly Machines, Sprites, Cloudflare Workers and Blacksmith, before settling on Blacksmith for interactive sessions and Sprites for background work (and after investigating some potential test flakes, which turned out to flake on the old runners too). The full suite went from a bit over 9 minutes to a bit over 3.

[post]: https://laughingmeme.org/2026/12/29/lost-islands-playtesters.html
[play]: https://lostislands.kellanem.com/
[rookery]: https://kellanem.com/rookery/
[testing]: https://kellanem.com/rookery/2027/testing-at-the-speed-of-agents/
[whetstone]: https://kellanem.com/rookery/2027/whetstone-how-lost-islands-outgrew-its-ci/
