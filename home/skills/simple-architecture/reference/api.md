# Public APIs

A public API is a contract other owners build on, so every route, parameter, and response field is expensive to remove. Keep it small and state exactly what it guarantees.

- **One collection read, many queries.** Searches, filters, views, and sort orders are query parameters on the collection `GET` (`/orders?status=open&customerId=...`), not a route per screen or filter (`/open-orders`, `/orders/by-customer`). A new route needs its own identity or lifecycle, or a different authorization boundary.
- **One write path for one or many.** When callers submit one or several equivalent items, one `POST` takes a bounded list; a single item is a list of one. State whether a batch is atomic or reports per-item outcomes, and accept an idempotency key [Stripe: Idempotency Keys].
- **Cursor pagination.** Order deterministically, ending in a unique tie-breaker; bound `limit`; make the cursor opaque and bound to the filters and order it was issued for, rejecting it when they change instead of silently running another query [Google AIP-158]. Return a next cursor only when another page exists, and a total only when it is exact and cheap.
- **Indexes follow documented queries.** List the supported query patterns (filters, order, expected volume), derive the smallest index set from them, and confirm with the query plan. An optional filter outside those patterns needs no index; the URL shape implies no schema.
- **Success means what the contract says.** `202 Accepted` means accepted, not done [RFC 9110] (see [communication](communication.md)). When your API fronts another owner's, its responses mean only what that owner's contract says: your own workflow states (queued, retrying, needs attention) belong to your API, and the downstream acknowledgment is not completion.
