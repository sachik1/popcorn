alter table popcorn_private.posts add column slot integer,add column breakdown jsonb;
create or replace function public.popcorn_rate(payload jsonb, previous timestamptz, film text, idx integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 me uuid:=auth.uid();
 r jsonb:=payload->'ratings'->(idx::text);
 stamp timestamptz;
 note_value text;
begin
 if me is null or not exists(select from popcorn_private.people where id=me) then raise exception 'Sign in first'; end if;
 if coalesce(jsonb_array_length(r->'categories'),0)<>5 or exists(
 select from jsonb_array_elements(r->'categories') x where jsonb_typeof(x)<>'number' or (x::text)::numeric not between 0 and 10
 ) then raise exception 'Rate all five categories'; end if;
 if r->>'score' is null then raise exception 'Missing overall rating'; end if;
 note_value:=coalesce(r->>'note','');
 if note_value<>'' and r->>'spoiler'='true' then note_value:='Spoiler • '||note_value; end if;
 stamp:=public.popcorn_save(payload,previous);
 delete from popcorn_private.posts where author=me and recipient is null and (title=film or (idx between 0 and 10 and title=regexp_replace(film,' \([0-9]{4}\)$','')));
 insert into popcorn_private.posts(author,title,score,note,slot,breakdown) values(me,film,(r->>'score')::numeric,note_value,idx,r->'categories');
 return jsonb_build_object('stamp',stamp,'circle',public.popcorn_social('read'));
end $$;
revoke all on function public.popcorn_rate from public,anon;
grant execute on function public.popcorn_rate to authenticated;
create or replace function public.popcorn_top(friend_name text) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce(jsonb_agg(to_jsonb(a)-'priority' order by score desc,priority nulls last,id desc),'[]') from (
select * from (
select distinct on(t.title) t.id,p.handle,t.title,t.note,t.score,t.created_at,false as mine,false as direct,t.breakdown,
(select ord from jsonb_array_elements(case when jsonb_typeof(b.library->'order')='array' then b.library->'order' else '[]'::jsonb end) with ordinality z(val,ord) where val=to_jsonb(t.slot) limit 1) as priority
from popcorn_private.posts t join popcorn_private.people p on t.author=p.id
left join public.popcorn_backups b on b.owner_id=p.id where t.recipient is null and p.handle=friend_name and exists(select from popcorn_private.connections c where c.accepted and ((c.sender=auth.uid() and c.recipient=p.id) or (c.sender=p.id and c.recipient=auth.uid())))
order by t.title,t.id desc) latest order by score desc,priority nulls last,id desc limit 5) a
$$;
revoke all on function public.popcorn_top from public,anon;
grant execute on function public.popcorn_top to authenticated;
create or replace function public.popcorn_social(action text, handle text default '', film text default '', stars numeric default null, comment_text text default '', post_id bigint default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid(); other uuid; result jsonb;
begin
 if me is null then raise exception 'Sign in first'; end if;
 if action='register' then
   insert into popcorn_private.people values(me,lower(trim($2))) on conflict(id) do nothing;
 elsif action in ('request','accept','remove','recommend') then
   select p.id into other from popcorn_private.people p where p.handle=lower(trim($2));
   if other is null or other=me then raise exception 'Check the friend username'; end if;
   if action='request' then
     insert into popcorn_private.connections(sender,recipient) values(me,other) on conflict do nothing;
   elsif action='accept' then
     update popcorn_private.connections set accepted=true where sender=other and recipient=me;
   elsif action='remove' then
     delete from popcorn_private.connections where (sender=me and recipient=other) or (sender=other and recipient=me);
   else
     if not exists(select from popcorn_private.connections where accepted and ((sender=me and recipient=other) or (sender=other and recipient=me))) then raise exception 'Add this friend first'; end if;
     insert into popcorn_private.posts(author,recipient,title,note) values(me,other,film,comment_text);
   end if;
 elsif action='share' then
   insert into popcorn_private.posts(author,title,score,note) values(me,film,stars,comment_text);
 elsif action='delete' then
   delete from popcorn_private.posts where author=me and id=post_id;
 elsif action<>'read' then raise exception 'Unknown action';
 end if;
 with contacts as (
 select p.id,p.handle,c.event_id,case when c.accepted then p.photo end as photo,case when c.accepted then 'friend' when c.sender=me then 'sent' else 'received' end as state
 from popcorn_private.connections c join popcorn_private.people p on p.id=case when c.sender=me then c.recipient else c.sender end
 where me in (c.sender,c.recipient)
 ), all_visible as (
 select t.id,p.handle,t.title,t.note,t.score,t.breakdown,t.created_at,t.author=me as mine,t.recipient is not null as direct
 from popcorn_private.posts t join popcorn_private.people p on p.id=t.author
 where (t.author=me and t.recipient is null) or
 ((t.recipient is null or t.recipient=me) and t.author in (select id from contacts where state='friend'))
 ), visible as (select * from all_visible where direct union all (select * from all_visible where not direct order by id desc limit 100))
 select jsonb_build_object('handle',(select p.handle from popcorn_private.people p where p.id=me),
 'contacts',coalesce((select jsonb_agg(jsonb_build_object('handle',c.handle,'state',c.state,'event',c.event_id,'photo',c.photo)) from contacts c),'[]'),
 'posts',coalesce((select jsonb_agg(v order by v.id desc) from visible v),'[]')) into result;
 return result;
exception when unique_violation then raise exception 'Username taken. Try another.';
end $$;
revoke all on function public.popcorn_social from public,anon;
grant execute on function public.popcorn_social to authenticated;

