-- AGOS: allow flood reports WITHOUT signing in (professor feedback: users will not think of
-- signing in during a disaster). Run once in the Supabase SQL editor, AFTER reviewing it.
-- The client sends name/email/phone with every report (same fields as Contact Us).

-- 1) Guest reports have no account, and every report carries contact details.
alter table public.reports alter column reporter_id drop not null;
alter table public.reports
    add column if not exists contact_name text,
    add column if not exists contact_email text,
    add column if not exists contact_phone text;

alter table public.reports drop constraint if exists reports_contact_lengths;
alter table public.reports add constraint reports_contact_lengths check (
    (contact_name  is null or char_length(contact_name)  between 1 and 120) and
    (contact_email is null or char_length(contact_email) between 3 and 254) and
    (contact_phone is null or char_length(contact_phone) between 7 and 20)
);

-- 2) Helper (security definer) so anon can attach photos to a guest report it just created
--    without needing SELECT access on public.reports.
create or replace function public.is_pending_guest_report(p_report_id uuid)
returns boolean
language sql security definer set search_path = public stable as $$
    select exists (
        select 1 from public.reports
        where id = p_report_id and reporter_id is null and status = 'pending'
          and created_at > now() - interval '15 minutes'
    );
$$;
grant execute on function public.is_pending_guest_report(uuid) to anon, authenticated;

-- 3) Guests can submit PENDING reports only (admin review queue still gates what becomes public).
drop policy if exists "Guests can submit pending reports" on public.reports;
create policy "Guests can submit pending reports"
    on public.reports for insert to anon
    with check (
        reporter_id is null and status = 'pending'
        and contact_name is not null and contact_email is not null and contact_phone is not null
    );

drop policy if exists "Guests can attach media to a new guest report" on public.report_media;
create policy "Guests can attach media to a new guest report"
    on public.report_media for insert to anon
    with check (public.is_pending_guest_report(report_id));

-- Signed-in users keep their existing policies (reporter_id = auth.uid()).

-- 4) Photo uploads from guests go to the "guest/" folder of the report-media bucket.
--    Replace report-media if VITE_REPORT_MEDIA_BUCKET differs.
drop policy if exists "Guests can upload report photos" on storage.objects;
create policy "Guests can upload report photos"
    on storage.objects for insert to anon
    with check (bucket_id = 'report-media' and (storage.foldername(name))[1] = 'guest');
-- Existing admin read policy already lets administrators view these photos.

-- Optional: also enable CAPTCHA / rate limiting in Supabase Auth settings or an Edge Function,
-- because anonymous inserts can be abused by bots.
