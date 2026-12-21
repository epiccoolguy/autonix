create table orders (
  id          bigserial primary key,
  customer_id bigint not null,
  items       jsonb not null,
  status      text not null check (status in ('open', 'shipped', 'cancelled')),
  created_at  timestamptz not null default now()
);
