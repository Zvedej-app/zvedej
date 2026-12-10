-- DSA čl. 16: mechanismus oznamování nezákonného obsahu (i pro lidi bez účtu)
-- a čl. 16 odst. 5: oznámení o rozhodnutí tomu, kdo obsah nahlásil.

/* ------------------------------ Nahlášení zvenku ------------------------------ */

alter table public.content_reports drop constraint if exists content_reports_kind_check;
alter table public.content_reports
  add constraint content_reports_kind_check check (kind in ('user', 'message', 'video', 'external'));

alter table public.content_reports
  add column if not exists notifier_name  text check (char_length(notifier_name) <= 120),
  add column if not exists notifier_email text check (char_length(notifier_email) <= 200),
  add column if not exists location       text check (char_length(location) <= 1000),
  add column if not exists category       text check (char_length(category) <= 40),
  add column if not exists good_faith     boolean not null default false;

-- Kontrola cíle v triggeru platí jen pro nahlášení z aplikace; nahlášení zvenku má místo cíle popis umístění.
create or replace function public.content_reports_before_insert()
returns trigger language plpgsql security definer
set search_path = public
as $$
declare
  m public.messages%rowtype;
  v public.challenge_videos%rowtype;
begin
  new.status := 'open';
  new.resolution := null;
  new.handled_by := null;
  new.handled_at := null;
  new.created_at := now();
  if new.kind = 'external' then
    new.target_user_id := null;
    new.message_id := null;
    new.video_id := null;
    new.snapshot := new.location;
    return new;
  elsif new.kind = 'message' then
    select * into m from public.messages where id = new.message_id;
    if m.id is null or m.recipient_id is distinct from new.reporter_id then
      raise exception 'REPORT_INVALID_TARGET';
    end if;
    new.target_user_id := m.sender_id;
    new.snapshot := m.body;
    new.video_id := null;
  elsif new.kind = 'video' then
    select * into v from public.challenge_videos where id = new.video_id;
    if v.id is null then
      raise exception 'REPORT_INVALID_TARGET';
    end if;
    new.target_user_id := v.user_id;
    new.snapshot := coalesce(v.caption, '') || E'\n' || v.video_url;
    new.message_id := null;
  else
    if new.target_user_id is null or not exists (select 1 from public.profiles where id = new.target_user_id) then
      raise exception 'REPORT_INVALID_TARGET';
    end if;
    select concat_ws(' | ', p.first_name || ' ' || p.last_name, p.motto, p.avatar_url)
      into new.snapshot from public.profiles p where p.id = new.target_user_id;
    new.message_id := null;
    new.video_id := null;
  end if;
  if new.target_user_id = new.reporter_id then
    raise exception 'REPORT_INVALID_TARGET';
  end if;
  return new;
end $$;

-- Veřejný formulář: kdokoli (i bez účtu) nahlásí obsah s náležitostmi podle čl. 16 odst. 2 DSA:
-- vysvětlení, proč je obsah nezákonný, přesné umístění, jméno a e-mail (kromě obsahu zneužívajícího děti)
-- a prohlášení o dobré víře.
create or replace function public.submit_public_report(
  p_location text, p_category text, p_explanation text, p_name text, p_email text, p_good_faith boolean
) returns uuid
language plpgsql security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_email text := nullif(btrim(coalesce(p_email, '')), '');
  v_name text := nullif(btrim(coalesce(p_name, '')), '');
begin
  if coalesce(p_good_faith, false) is not true then
    raise exception 'GOOD_FAITH_REQUIRED';
  end if;
  if char_length(btrim(coalesce(p_location, ''))) < 3 or char_length(btrim(coalesce(p_explanation, ''))) < 10 then
    raise exception 'REPORT_INCOMPLETE';
  end if;
  if p_category not in ('illegal', 'csam', 'violence', 'hate', 'privacy', 'copyright', 'fraud', 'other') then
    raise exception 'REPORT_INCOMPLETE';
  end if;
  -- jméno a e-mail jsou povinné kromě obsahu zneužívajícího děti (čl. 16 odst. 2 písm. c)
  if p_category <> 'csam' and (v_name is null or v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') then
    raise exception 'CONTACT_REQUIRED';
  end if;
  -- ochrana proti zahlcení: nejvýš 30 nahlášení zvenku za hodinu
  if (select count(*) from public.content_reports where kind = 'external' and created_at > now() - interval '1 hour') >= 30 then
    raise exception 'RATE_LIMIT';
  end if;
  insert into public.content_reports (reporter_id, kind, reason, location, category, notifier_name, notifier_email, good_faith)
  values (auth.uid(), 'external', left(btrim(p_explanation), 500), left(btrim(p_location), 1000), p_category,
          left(v_name, 120), left(v_email, 200), true)
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function public.submit_public_report(text, text, text, text, text, boolean) from public;
grant execute on function public.submit_public_report(text, text, text, text, text, boolean) to anon, authenticated;

/* ------------------------------ Přehled pro správce ------------------------------ */

drop function if exists public.admin_list_reports(text);
create or replace function public.admin_list_reports(p_status text default 'open')
returns table (
  id uuid,
  kind text,
  status text,
  reason text,
  snapshot text,
  resolution text,
  created_at timestamptz,
  handled_at timestamptz,
  reporter_id uuid,
  reporter_name text,
  target_user_id uuid,
  target_name text,
  target_banned boolean,
  message_id uuid,
  video_id uuid,
  video_url text,
  video_hidden boolean,
  same_target_reports bigint,
  notifier_name text,
  notifier_email text,
  location text,
  category text
)
language plpgsql stable security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN';
  end if;
  return query
  select r.id, r.kind, r.status, r.reason, r.snapshot, r.resolution, r.created_at, r.handled_at,
         r.reporter_id, btrim(rp.first_name || ' ' || rp.last_name),
         r.target_user_id, btrim(tp.first_name || ' ' || tp.last_name), tp.banned_at is not null,
         r.message_id, r.video_id, v.video_url, v.hidden,
         (select count(*) from public.content_reports r2
           where r2.status = 'open' and r2.target_user_id = r.target_user_id),
         r.notifier_name, r.notifier_email, r.location, r.category
    from public.content_reports r
    left join public.profiles rp on rp.id = r.reporter_id
    left join public.profiles tp on tp.id = r.target_user_id
    left join public.challenge_videos v on v.id = r.video_id
   where p_status is null or r.status = p_status
   order by r.created_at desc
   limit 200;
end $$;
revoke execute on function public.admin_list_reports(text) from public, anon;
grant execute on function public.admin_list_reports(text) to authenticated;

/* ------------------------------ Oznámení o rozhodnutí ------------------------------ */

alter table public.moderation_notices drop constraint if exists moderation_notices_kind_check;
alter table public.moderation_notices
  add constraint moderation_notices_kind_check
  check (kind in ('content_removed', 'banned', 'unbanned', 'appeal_upheld', 'appeal_granted', 'report_actioned', 'report_dismissed'));

-- Kdo nahlásil obsah z aplikace, dostane po vyřízení oznámení s rozhodnutím (čl. 16 odst. 5 DSA).
-- Nahlášení zvenku vyřizuje správce e-mailem na adresu z formuláře.
create or replace function public.content_reports_after_decision()
returns trigger language plpgsql security definer
set search_path = public
as $$
begin
  if old.status = 'open' and new.status in ('actioned', 'dismissed') and new.reporter_id is not null then
    insert into public.moderation_notices (user_id, kind, reason)
    values (new.reporter_id, case when new.status = 'actioned' then 'report_actioned' else 'report_dismissed' end,
            case when new.resolution in ('remove', 'ban', 'dismiss') then null else new.resolution end);
  end if;
  return new;
end $$;
drop trigger if exists content_reports_after_decision on public.content_reports;
create trigger content_reports_after_decision
after update of status on public.content_reports
for each row execute function public.content_reports_after_decision();
