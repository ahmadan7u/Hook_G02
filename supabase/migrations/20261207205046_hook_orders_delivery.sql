create type order_payment_status as enum ('awaiting_payment','under_review','approved','rejected','expired','refunded');
create type order_store_status as enum ('new','accepted','preparing','ready','picked_up','rejected','cancelled');
create type delivery_status as enum ('awaiting_courier','courier_assigned','at_store','picked_up','delivering','delivered','failed');
create type bid_status as enum ('pending','chosen','declined');

create table couriers (
  profile_id uuid primary key references profiles(id) on delete cascade,
  is_available boolean not null default false,
  vehicle text,
  zones jsonb not null default '[]',
  is_verified boolean not null default false,
  rating numeric(3,2) not null default 0,
  trips integer not null default 0
);
alter table couriers enable row level security;

create table orders (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references profiles(id) on delete set null,
  address_snapshot jsonb not null,
  zone_id uuid references delivery_zones(id),
  delivery_mode delivery_mode not null default 'private',
  payment_status order_payment_status not null default 'awaiting_payment',
  payment_ref text,
  products_total numeric(10,2) not null default 0,
  delivery_total numeric(10,2) not null default 0,
  total numeric(10,2) not null default 0,
  created_at timestamptz not null default now()
);
alter table orders enable row level security;
create index on orders (customer_id);
create unique index on orders (payment_ref) where payment_ref is not null;

create table order_stores (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id) on delete cascade,
  store_id uuid not null references stores(id) on delete set null,
  status order_store_status not null default 'new',
  subtotal numeric(10,2) not null default 0,
  commission numeric(10,2) not null default 0
);
alter table order_stores enable row level security;
create index on order_stores (order_id);
create index on order_stores (store_id);

create table order_items (
  id uuid primary key default gen_random_uuid(),
  order_store_id uuid not null references order_stores(id) on delete cascade,
  product_id uuid references products(id) on delete set null,
  offer_id uuid references offers(id),
  title_snapshot text not null,
  price_snapshot numeric(10,2) not null,
  qty integer not null default 1,
  size text
);
alter table order_items enable row level security;
create index on order_items (order_store_id);

create table deliveries (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id) on delete cascade,
  courier_id uuid references profiles(id) on delete set null,
  status delivery_status not null default 'awaiting_courier',
  fee numeric(10,2),
  eta_minutes integer,
  platform_cut numeric(10,2) not null default 0,
  created_at timestamptz not null default now()
);
alter table deliveries enable row level security;
create index on deliveries (order_id);
create index on deliveries (courier_id);

create table delivery_bids (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id) on delete cascade,
  courier_id uuid not null references profiles(id) on delete cascade,
  price numeric(10,2) not null,
  eta_minutes integer,
  status bid_status not null default 'pending',
  created_at timestamptz not null default now(),
  unique (order_id, courier_id)
);
alter table delivery_bids enable row level security;
create index on delivery_bids (order_id);
create index on delivery_bids (courier_id);
