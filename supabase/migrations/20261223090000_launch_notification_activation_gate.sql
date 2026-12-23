-- Keep the existing launch subscriber list, but make dispatch explicitly owner-activated.
-- A NULL launch_at and launch_activated=false mean the countdown and email dispatch are paused.
alter table public.launch_notification_config
  add column if not exists launch_at timestamptz,
  add column if not exists launch_activated boolean not null default false;

update public.launch_notification_config
set launch_at = null,
    launch_activated = false
where singleton = true;

create index if not exists launch_notification_subscribers_pending_idx
  on public.launch_notification_subscribers (created_at)
  where notification_sent_at is null;

-- Subscribers and dispatch credentials are only accessed by trusted Edge Functions.
revoke all on table public.launch_notification_config from anon, authenticated;
revoke all on table public.launch_notification_subscribers from anon, authenticated;
