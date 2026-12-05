-- Smarter nickname filter (applied to the "echo" project, Dec 2026).
-- Words of 4 letters or fewer only match as a separate word or when the whole name spells them
-- (avoids false alarms like Peacock, Spoon, Grape, Raccoon, Button, Canal).
-- Longer words match anywhere, including when spaced out with dots/dashes/underscores.
create or replace function private.nickname_is_clean(n text)
returns boolean language sql stable security definer set search_path = '' as $$
  with nm as (
    select lower(n) as raw,
           regexp_replace(lower(n), '[ _.\-]+', '', 'g') as squashed,
           ' ' || btrim(regexp_replace(lower(n), '[ _.\-]+', ' ', 'g')) || ' ' as spaced
  )
  select not exists (
    select 1 from public.blocked_words b, nm
    where case
      when char_length(b.word) <= 4
        then position(' ' || lower(b.word) || ' ' in nm.spaced) > 0
          or nm.squashed = lower(b.word)
      when position(' ' in b.word) > 0
        then position(lower(b.word) in nm.spaced) > 0
          or position(replace(lower(b.word), ' ', '') in nm.squashed) > 0
      else position(lower(b.word) in nm.raw) > 0
        or position(lower(b.word) in nm.squashed) > 0
    end
  );
$$;

-- The blocked_words table is filled from the English and Turkish lists of
-- "List of Dirty, Naughty, Obscene and Otherwise Bad Words" (LDNOOBW, CC BY 4.0):
-- https://github.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words
-- (545 entries; "twink" removed because it blocked the name "Twinkle").
