-- Read-only catalog inventory for the Africa payment migration and its
-- activation/referral dependencies. Contains schema metadata, not member data.
with tracked_tables(table_name) as (
  values
    ('obpay_africa_country_settings'),
    ('obpay_africa_activation_prices'),
    ('activation_payment_quotes'),
    ('activation_payment_attempts'),
    ('activation_payment_submissions'),
    ('referrals'),
    ('reward_ledger'),
    ('email_outbox')
),
columns_found as (
  select jsonb_agg(jsonb_build_object(
    'table', c.table_name,
    'column', c.column_name,
    'type', c.data_type,
    'nullable', c.is_nullable,
    'default', c.column_default
  ) order by c.table_name, c.ordinal_position) as details
  from information_schema.columns c
  join tracked_tables t using (table_name)
  where c.table_schema = 'public'
),
constraints_found as (
  select jsonb_agg(jsonb_build_object(
    'table', r.relname,
    'name', c.conname,
    'type', c.contype,
    'validated', c.convalidated,
    'definition', pg_get_constraintdef(c.oid)
  ) order by r.relname, c.conname) as details
  from pg_constraint c
  join pg_class r on r.oid = c.conrelid
  join pg_namespace n on n.oid = r.relnamespace
  join tracked_tables t on t.table_name = r.relname
  where n.nspname = 'public'
),
indexes_found as (
  select jsonb_agg(jsonb_build_object(
    'table', tablename,
    'name', indexname,
    'definition', indexdef
  ) order by tablename, indexname) as details
  from pg_indexes
  where schemaname = 'public'
    and tablename in (select table_name from tracked_tables)
),
policies_found as (
  select jsonb_agg(jsonb_build_object(
    'table', p.tablename,
    'name', p.policyname,
    'command', p.cmd,
    'roles', p.roles,
    'using', p.qual,
    'check', p.with_check
  ) order by p.tablename, p.policyname) as details
  from pg_policies p
  join tracked_tables t on t.table_name = p.tablename
  where p.schemaname = 'public'
),
table_security_found as (
  select jsonb_agg(jsonb_build_object(
    'table', t.table_name,
    'exists', r.oid is not null,
    'rls_enabled', coalesce(r.relrowsecurity, false),
    'rls_forced', coalesce(r.relforcerowsecurity, false),
    'grants', case when r.oid is null then '[]'::jsonb else coalesce((
      select jsonb_agg(jsonb_build_object(
        'role', coalesce(gr.rolname, 'PUBLIC'),
        'privilege', x.privilege_type,
        'grantable', x.is_grantable
      ) order by coalesce(gr.rolname, 'PUBLIC'), x.privilege_type)
      from aclexplode(coalesce(r.relacl, acldefault('r', r.relowner))) x
      left join pg_roles gr on gr.oid = x.grantee
      where x.grantee = 0 or gr.rolname in ('anon', 'authenticated', 'service_role')
    ), '[]'::jsonb) end,
    'authenticated_non_read_grants', case when r.oid is null then '[]'::jsonb else coalesce((
      select jsonb_agg(x.privilege_type order by x.privilege_type)
      from aclexplode(coalesce(r.relacl, acldefault('r', r.relowner))) x
      join pg_roles gr on gr.oid = x.grantee
      where gr.rolname = 'authenticated'
        and x.privilege_type <> 'SELECT'
    ), '[]'::jsonb) end
  ) order by t.table_name) as details
  from tracked_tables t
  left join pg_class r on r.relname = t.table_name
  left join pg_namespace n on n.oid = r.relnamespace and n.nspname = 'public'
  where r.oid is null or n.oid is not null
),
triggers_found as (
  select jsonb_agg(jsonb_build_object(
    'table', r.relname,
    'name', g.tgname,
    'definition', pg_get_triggerdef(g.oid),
    'function', p.proname,
    'function_security_definer', p.prosecdef,
    'function_search_path', p.proconfig
  ) order by r.relname, g.tgname) as details
  from pg_trigger g
  join pg_class r on r.oid = g.tgrelid
  join pg_namespace n on n.oid = r.relnamespace
  join tracked_tables t on t.table_name = r.relname
  join pg_proc p on p.oid = g.tgfoid
  where n.nspname = 'public'
    and not g.tgisinternal
),
functions_found as (
  select jsonb_agg(jsonb_build_object(
    'name', p.proname,
    'arguments', pg_get_function_identity_arguments(p.oid),
    'returns', pg_get_function_result(p.oid),
    'security_definer', p.prosecdef,
    'search_path', p.proconfig,
    'acl', coalesce(p.proacl::text, 'default'),
    'commission_snapshot_fields_present',
      p.proname <> 'process_package_activation_verified' or (
        position('new.commission_l1_ugx' in lower(p.prosrc)) > 0
        and position('new.commission_l2_ugx' in lower(p.prosrc)) > 0
        and position('new.commission_l3_ugx' in lower(p.prosrc)) > 0
      ),
    'commission_writes_idempotent',
      p.proname <> 'process_package_activation_verified' or (
        position('on conflict (transaction_id) do nothing' in lower(p.prosrc)) > 0
        and position('on conflict (idempotency_key) do nothing' in lower(p.prosrc)) > 0
      )
  ) order by p.proname, pg_get_function_identity_arguments(p.oid)) as details
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in (
      'obpay_africa_normalize_phone',
      'create_obpay_africa_activation_attempt',
      'process_obpay_africa_activation_status',
      'record_obpay_collection_response',
      'process_obpay_activation_status',
      'consume_edge_rate_limit',
      'process_package_activation_verified',
      'update_obpay_africa_country_config'
    )
)
select 'columns' as section, coalesce(details, '[]'::jsonb) as details from columns_found
union all
select 'constraints', coalesce(details, '[]'::jsonb) from constraints_found
union all
select 'indexes', coalesce(details, '[]'::jsonb) from indexes_found
union all
select 'policies', coalesce(details, '[]'::jsonb) from policies_found
union all
select 'table_security', coalesce(details, '[]'::jsonb) from table_security_found
union all
select 'triggers', coalesce(details, '[]'::jsonb) from triggers_found
union all
select 'functions', coalesce(details, '[]'::jsonb) from functions_found
order by section;
