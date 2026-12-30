alter table popcorn_private.people add column onboarding_step integer not null default 2 check(onboarding_step between 0 and 2), add column favorites text[] not null default '{}';

create function popcorn_private.popcorn_signup() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.raw_user_meta_data ? 'popcorn_username' then
   insert into popcorn_private.people(id,handle,onboarding_step)
   values(new.id,lower(trim(new.raw_user_meta_data->>'popcorn_username')),0);
 end if;
 return new;
end $$;
revoke all on function popcorn_private.popcorn_signup from public,anon,authenticated;
create trigger popcorn_signup after insert on auth.users for each row execute function popcorn_private.popcorn_signup();

create function public.popcorn_onboarding(step_value integer default null,choices text[] default null)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Sign in first'; end if;
 if step_value is not null then
   if cardinality(choices)>80 or length(choices::text)>8000 then raise exception 'Too many choices'; end if;
   update popcorn_private.people set onboarding_step=greatest(onboarding_step,step_value),favorites=coalesce(choices,favorites) where id=auth.uid();
 end if;
 return coalesce((select jsonb_build_object('step',onboarding_step,'favorites',favorites) from popcorn_private.people where id=auth.uid()),'{"step":2,"favorites":[]}'::jsonb);
end $$;
revoke all on function public.popcorn_onboarding from public,anon;
grant execute on function public.popcorn_onboarding to authenticated;
