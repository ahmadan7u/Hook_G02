-- Hook core schema: roles, profiles, stores, products, offers, zones, addresses
create type user_role as enum ('customer','merchant','courier','admin');
create type store_layout as enum ('grid','rail','bakery','supermarket');
create type store_owner_type as enum ('merchant','platform');
create type offer_kind as enum ('percent','price');
create type delivery_mode as enum ('private','consolidated');

-- profiles: one row per auth user
create table profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role user_role not null default 'customer',
  full_name text not null default '',
  phone text,
  avatar_url text,
  created_at timestamptz not null default now()
);
alter table profiles enable row level security;

-- auto-create a profile when a new auth user signs up
create function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, full_name, phone)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name',''), new.raw_user_meta_data->>'phone');
  return new;
end; $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function handle_new_user();

-- admin check used by RLS; SECURITY DEFINER avoids recursive RLS on profiles
create function is_admin() returns boolean
language sql security definer stable set search_path = public as $$
  select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin');
$$;

create table delivery_zones (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  consolidated_fee numeric(10,2) not null default 0,
  is_active boolean not null default true
);
alter table delivery_zones enable row level security;

create table stores (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid references profiles(id) on delete set null,
  owner_type store_owner_type not null default 'merchant',
  name text not null,
  category text,
  layout store_layout not null default 'grid',
  is_verified boolean not null default false,
  is_open boolean not null default true,
  commission_rate numeric(5,2) not null default 10,
  created_at timestamptz not null default now()
);
alter table stores enable row level security;
create index on stores (owner_id);

create table products (
  id uuid primary key default gen_random_uuid(),
  store_id uuid not null references stores(id) on delete cascade,
  title text not null,
  description text,
  price numeric(10,2) not null,
  category text,
  images jsonb not null default '[]',
  sizes jsonb not null default '[]',
  stock integer,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table products enable row level security;
create index on products (store_id);

create table offers (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references products(id) on delete cascade,
  store_id uuid not null references stores(id) on delete cascade,
  kind offer_kind not null,
  percent numeric(5,2),
  offer_price numeric(10,2),
  price_before numeric(10,2) not null,
  details text,
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  created_at timestamptz not null default now()
);
alter table offers enable row level security;
create index on offers (product_id);
create index on offers (ends_at);

create table addresses (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references profiles(id) on delete cascade,
  zone_id uuid references delivery_zones(id),
  description text not null,
  phone text,
  lat double precision,
  lng double precision,
  created_at timestamptz not null default now()
);
alter table addresses enable row level security;
create index on addresses (customer_id);
