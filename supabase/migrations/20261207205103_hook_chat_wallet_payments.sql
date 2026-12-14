create type conversation_type as enum ('store','delivery');
create type message_kind as enum ('text','quick','system');
create type payment_status as enum ('pending','confirmed','failed','refunded');
create type wallet_party as enum ('merchant','courier');
create type payout_status as enum ('requested','paid','rejected');

create table conversations (
  id uuid primary key default gen_random_uuid(),
  type conversation_type not null,
  order_id uuid references orders(id) on delete cascade,
  customer_id uuid not null references profiles(id) on delete cascade,
  store_id uuid references stores(id) on delete cascade,
  courier_id uuid references profiles(id) on delete cascade,
  closed_at timestamptz,
  created_at timestamptz not null default now()
);
alter table conversations enable row level security;
create index on conversations (customer_id);
create index on conversations (store_id);
create index on conversations (courier_id);

create table messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references conversations(id) on delete cascade,
  sender_id uuid not null references profiles(id) on delete set null,
  kind message_kind not null default 'text',
  body text not null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
alter table messages enable row level security;
create index on messages (conversation_id);

create table payments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id) on delete cascade,
  method text not null default 'jawwal_pay',
  status payment_status not null default 'pending',
  amount numeric(10,2) not null,
  reference text,
  confirmed_by uuid references profiles(id),
  confirmed_at timestamptz,
  created_at timestamptz not null default now()
);
alter table payments enable row level security;
create index on payments (order_id);
create unique index on payments (reference) where reference is not null;

create table wallets (
  profile_id uuid not null references profiles(id) on delete cascade,
  party wallet_party not null,
  available numeric(10,2) not null default 0,
  pending numeric(10,2) not null default 0,
  primary key (profile_id, party)
);
alter table wallets enable row level security;

create table wallet_entries (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references profiles(id) on delete cascade,
  party wallet_party not null,
  order_id uuid references orders(id) on delete set null,
  amount numeric(10,2) not null,
  kind text not null,
  created_at timestamptz not null default now()
);
alter table wallet_entries enable row level security;
create index on wallet_entries (profile_id);

create table payout_requests (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references profiles(id) on delete cascade,
  party wallet_party not null,
  amount numeric(10,2) not null,
  status payout_status not null default 'requested',
  created_at timestamptz not null default now()
);
alter table payout_requests enable row level security;
create index on payout_requests (profile_id);

create table reviews (
  id uuid primary key default gen_random_uuid(),
  order_store_id uuid not null references order_stores(id) on delete cascade,
  customer_id uuid not null references profiles(id) on delete cascade,
  rating integer not null check (rating between 1 and 5),
  text text,
  created_at timestamptz not null default now()
);
alter table reviews enable row level security;
create index on reviews (order_store_id);
