alter table popcorn_private.people add column photo text;
update popcorn_private.people set onboarding_step=1 where onboarding_step=2 and cardinality(favorites)=0;

create view popcorn_private.accounts with (security_invoker=true) as
select u.id,u.email,p.handle as username,p.favorites,
array(select case when i::int>=11 then b.library->'extra'->>(i::int-11) else (array['The Grand Budapest Hotel','Past Lives','Perfect Days','Amélie','Before Sunrise','Parasite','Interstellar','The Holdovers','Tampopo','Paris, Texas','The Lunchbox'])[i::int+1] end from jsonb_array_elements_text(b.library->'saved') i) as watchlist,
array(select f.handle from popcorn_private.connections c join popcorn_private.people f on f.id=case when c.sender=u.id then c.recipient else c.sender end where c.accepted and u.id in(c.sender,c.recipient)) friends
from auth.users u left join popcorn_private.people p on p.id=u.id left join public.popcorn_backups b on b.owner_id=u.id;
revoke all on popcorn_private.accounts from public,anon,authenticated;

create function public.popcorn_account(image_value text default null) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if length(image_value)>180000 then raise exception 'Image too large'; end if;
 if image_value is not null then update popcorn_private.people set photo=nullif(image_value,'') where id=auth.uid(); end if;
 return (select jsonb_build_object('email',u.email,'photo',p.photo) from auth.users u left join popcorn_private.people p on p.id=u.id where u.id=auth.uid());
end $$;
revoke all on function public.popcorn_account from public,anon;
grant execute on function public.popcorn_account to authenticated;

create table popcorn_private.throttle(k text primary key, started timestamptz, n int);
alter table popcorn_private.throttle enable row level security;
create function public.popcorn_entry(handle_value text,source_value text,creating boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare hits int; k1 text;
begin
 delete from popcorn_private.throttle where started<now()-interval '15 minutes';
 foreach k1 in array array[(case when creating then 'signup:' else 'login:' end)||source_value,'user:'||handle_value] loop
 insert into popcorn_private.throttle as t values(k1,now(),1) on conflict(k) do update set n=t.n+1 returning n into hits;
 if hits>(case when creating then 8 else 25 end) then return '{"limited":true}'::jsonb; end if;
 end loop;
 return jsonb_build_object('email',(select u.email from auth.users u join popcorn_private.people p on u.id=p.id where p.handle=handle_value));
end $$;
revoke all on function public.popcorn_entry from public,anon,authenticated;
grant execute on function public.popcorn_entry to service_role;
create function public.popcorn_top(friend_name text) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce(jsonb_agg(a order by score desc,id desc),'[]') from (
select * from (
select distinct on(t.title) t.id,p.handle,t.title,t.note,t.score,t.created_at,false as mine,false as direct
from popcorn_private.posts t join popcorn_private.people p on t.author=p.id
where t.recipient is null and p.handle=friend_name and exists(select from popcorn_private.connections c where c.accepted and ((c.sender=auth.uid() and c.recipient=p.id) or (c.sender=p.id and c.recipient=auth.uid())))
order by t.title,t.id desc) latest order by score desc,id desc limit 5) a
$$;
revoke all on function public.popcorn_top from public,anon;
grant execute on function public.popcorn_top to authenticated;
