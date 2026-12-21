---
name: simple-api
description: Designs and reviews small, clear HTTP APIs. Use when choosing API resources, routes, methods, query patterns, batch submissions, pagination, or storage indexes for documented queries.
---

# Simple API

Design the smallest HTTP interface that makes the domain's resources and supported access patterns clear. Prefer `GET` for reads and `POST` for writes. Do not add a route for each filter, view, client screen, or internal processing step.

This skill covers the public HTTP contract. Use the `simple-code` skill for implementation choices, `simple-architecture` for process, data-ownership, or security boundaries, and `simple-testing` for contract test strategy.

## Shape the API

1. **Choose resources clients recognize.** Use stable nouns for things callers can create, retrieve, or search. Collections use a consistent plural path; a resource with its own identity and useful representation can have a path beneath its collection. Do not expose tables, workers, or internal layers as resources merely because they exist in the implementation.
2. **Use `GET` for reads.** A collection `GET` returns the collection in one consistent shape. Put documented filters, search terms, sort order, and page controls in query parameters. Prefer `/items?status=active&accountId=...` over separate `/active-items`, `/items/search`, and `/items/by-account` routes.
3. **Use `POST` for writes.** Put creation and submission data in the request body. When one operation naturally accepts one or many equivalent items, use one path and a collection-shaped body that supports both; validate its bounds and define whether the batch is atomic or can partially succeed. Define idempotency where retries could duplicate effects.
4. **Keep the contract explicit.** Document filter combinations and defaults, ordering, validation and error responses, authorization, idempotency, and what success means. A `202 Accepted` means the request was accepted, not that downstream work completed.
5. **Add another route or method only for a real distinction.** A separately addressable resource, an independent lifecycle action such as cancellation, or a different authorization/security boundary can justify a distinct route. Use `PUT` when callers replace a resource, `PATCH` for partial updates, and `DELETE` for deletion when those are actual supported semantics. Do not add methods or action routes just to mirror implementation steps.

## Search, pagination, and storage

- Document query patterns before designing indexes. For each supported pattern, record its filters, ordering, expected volume, and latency needs; then select the smallest index set that serves those patterns. Compound-index column order must match the actual predicates and sort. Treat candidate indexes as hypotheses and verify with the database's query plan and observed workload.
- Do not index every optional filter or add an endpoint for every filter combination. A filter that is not an important supported access pattern may be validated but need not have a dedicated index.
- For a growing or changing collection, prefer bounded cursor pagination when clients need to continue through a stable ordered result set. Define a deterministic order with a unique tie-breaker, bound `limit`, make the cursor opaque, and bind it to the relevant filters and ordering. Require clients to repeat filters or preserve them in the cursor; never let a cursor silently change the query.
- Return the current page's items and count, plus a next cursor only when another page exists. Include an exact total only when the system can provide it accurately and economically; a cumulative count is not an exact total.

## Asynchronous operator workflow example

For an operator tool that submits instructions to another service, a compact interface might expose a searchable work-item collection, one submission path for one or many equivalent instructions, and a separately addressable submission group when callers need to retrieve its progress:

```http
GET /v1/requests?state=open&subject=...&limit=50
GET /v1/requests?view=history&from=...&to=...&limit=50&cursor=...
```

Keep supported search patterns on the collection GET rather than creating routes for each view or filter. Use a bounded limit and opaque cursor, with a deterministic order and documented filter behavior. Return the page and its count, and a next cursor when more results exist; do not imply that a cumulative count is an exact total.

Submit one or many equivalent instructions through one POST path and a bounded collection-shaped body. Use an idempotency key when retries could create duplicate effects. A single instruction can use the same shape with one item. Give a submission group its own GET route only if it has an independent identity and callers need its progress. Derive index candidates from the documented filters and ordering, then verify them against query plans; do not infer a storage schema from the HTTP shape.

### External contract is not operator workflow state

Keep the downstream service's documented response separate from the operator's workflow model. A downstream acknowledgment means only what that service's public contract says it means. Internal states such as waiting, in progress, undergoing another attempt, done, or requiring operator attention describe the caller's own processing and are not downstream response states unless the downstream contract explicitly defines them.

Expose internal workflow states only through the operator-facing API when useful and documented. Do not infer that downstream acceptance means internal work is complete, present internal states as values guaranteed by the downstream service, or let an internal state list silently become part of the external contract. State precisely what each API's success response guarantees.
