-- Avatars, avatar colour and equipped ball (applied to the "echo" project, Dec 2026).
alter table public.profiles
  add column if not exists avatar_color integer,
  add column if not exists ball text;

alter table public.profiles
  add constraint avatar_valid check (avatar is null or avatar in
    ('orb','ring','diamond','star','wave','triangle','eye','moon','crown','void','spiral','echo')),
  add constraint avatar_color_valid check (avatar_color is null or avatar_color in (190,220,265,320,355,25,48,140)),
  add constraint ball_valid check (ball is null or ball in ('classic','prism','eclipse','twin'));

grant update (avatar_color, ball) on public.profiles to authenticated;
