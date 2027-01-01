# Rosy: build 116 (1.0.68) results, 2027-01-01

Test plan: [`ROSY_BUILD_116_SHORT_LIST.md`](ROSY_BUILD_116_SHORT_LIST.md). Run by the Rosy session; the M4 session opened the four pictures.

**Everything passed, and no page stayed busy.**

- Permissions: there in about 2 seconds and quiet (115: 20 to 30). Folding the sidebar there: within a second (115: 30 to 60).
  Finder and back three times: quiet 5 seconds later.
- Runtimes, Insights, Projects, Cloud Models and Server open in under 2 seconds, Skills and Keys in about 4. All quiet.

Small flaws in the narrow window, fixed after 116 and checked on the M4 (they look the same on both Macs):

- Descriptions on Permissions were cut after two lines.
- Insights split the number in a tile over two lines ("16 / 19"; seen in the picture, not in the report). The four tiles now go two by two
  (`EvenTiles`) when the widest doesn't fit.

The Insights tab row is cut at the edge by design: it scrolls sideways.

Also seen in the Insights picture: rows marked failed after 0 to 1 ms for Osaurus account requests. Leaving the Credits page while it loads cancels
the requests it hasn't made yet, and each was logged as failed though nothing was sent. They are no longer logged (`OsaurusRouterAPIClient.perform`).

Later: the thinking step with Reduce Motion, never run on Rosy for lack of a model, is covered by `DisclosureHeightTests.reduceMotionOpensAtOnce`.
