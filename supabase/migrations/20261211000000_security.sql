-- Bezpečnost: denní limit nahrávání videí a limit oznámení DSA na jeden e-mail.

-- Nejvýš 20 nahraných videí za 24 hodin na uživatele (výzva i videa pro trenéra).
-- Velikost (80 MB) a typ souboru hlídají už nastavení bucketů, složku vlastníka jejich politiky.
-- Počítá se funkcí s právy vlastníka – politika by jinak viděla jen soubory, které smí uživatel číst.
create or replace function public.recent_video_uploads()
returns bigint language sql stable security definer
set search_path = storage, public
as $$
  select count(*) from storage.objects
   where owner = auth.uid()
     and bucket_id in ('challenge-videos', 'training-videos')
     and created_at > now() - interval '1 day'
$$;
revoke execute on function public.recent_video_uploads() from public, anon;
grant execute on function public.recent_video_uploads() to authenticated;

drop policy if exists "video upload quota" on storage.objects;
create policy "video upload quota" on storage.objects
  as restrictive for insert to authenticated
  with check (bucket_id not in ('challenge-videos', 'training-videos') or public.recent_video_uploads() < 20);

-- Veřejný formulář DSA: nejvýš 5 oznámení za hodinu z jednoho e-mailu (vedle celkového limitu 30 za hodinu).
create or replace function public.dsa_report_email_limit()
returns trigger language plpgsql security definer
set search_path = public
as $$
begin
  if new.kind = 'external' and new.notifier_email is not null and (
    select count(*) from public.content_reports
     where kind = 'external' and lower(notifier_email) = lower(new.notifier_email)
       and created_at > now() - interval '1 hour'
  ) >= 5 then
    raise exception 'RATE_LIMIT';
  end if;
  return new;
end $$;
drop trigger if exists content_reports_email_limit on public.content_reports;
create trigger content_reports_email_limit
before insert on public.content_reports
for each row execute function public.dsa_report_email_limit();
