create table popcorn_private.nights(
 id uuid primary key default gen_random_uuid(), host uuid references auth.users on delete cascade,
 expires timestamptz default now()+interval '24 hours', deck text[]);
create table popcorn_private.seats(
 room uuid references popcorn_private.nights on delete cascade,
 player uuid references auth.users on delete cascade, picks text[] not null,
 votes boolean[] default '{}',primary key(room,player));
alter table popcorn_private.nights enable row level security;
alter table popcorn_private.seats enable row level security;

create function public.popcorn_night(op text,code uuid default null,choices text[] default null,pos integer default null,liked boolean default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid(); n popcorn_private.nights; v boolean[]; members text[]; done int; winners text[];
begin
 if me is null or not exists(select from popcorn_private.people where id=me) then raise exception 'Sign in first'; end if;
 if op='create' then
 delete from popcorn_private.nights where expires<now();
 insert into popcorn_private.nights(host) values(me) returning id into code;
 end if;
 select * into n from popcorn_private.nights where id=code and expires>now() for update;
 if not found then raise exception 'Invite invalid or expired'; end if;
 if op in ('join','create') and n.deck is null and not exists(select from popcorn_private.seats where player=me and room=code) then
 if coalesce(cardinality(choices),0) not between 5 and 20 or length(choices::text)>6000 or exists(select from unnest(choices) x where x is null or trim(x)='') then raise exception 'Wait for your recommendations'; end if;
 insert into popcorn_private.seats(room,player,picks) values(code,me,choices);
 end if;
 select votes into v from popcorn_private.seats where player=me and room=code;
 if not found then raise exception 'Voting already started or you have not joined'; end if;
 if op='start' and n.host=me and n.deck is null then
 if (select count(*) from popcorn_private.seats where room=code)<2 then raise exception 'Invite another player first'; end if;
 select array(select title from popcorn_private.seats s cross join lateral unnest(s.picks) with ordinality x(title,rnk)
 where room=code group by title order by sum(21-rnk) desc,md5(title||code::text) limit 15) into n.deck;
 if cardinality(n.deck)<5 then raise exception 'Need five distinct picks'; end if;
 update popcorn_private.nights set deck=n.deck where id=code;
 elsif op='vote' and liked is not null and pos=cardinality(v) and pos<cardinality(n.deck) then
 v:=array_append(v,liked);
 update popcorn_private.seats set votes=v where room=code and player=me;
 end if;
 select array_agg(p.handle order by p.handle),count(*) filter(where cardinality(s.votes)=cardinality(n.deck)) into members,done
 from popcorn_private.seats s join popcorn_private.people p on p.id=s.player where s.room=code;
 if done=cardinality(members) then
 select array(select n.deck[i] from generate_subscripts(n.deck,1) i cross join popcorn_private.seats s where s.room=code group by i order by sum(s.votes[i]::int) desc,i limit 5) into winners;
 end if;
 return jsonb_build_object('code',code,'host',me=n.host,'members',members,'deck',n.deck,'position',cardinality(v),'done',done,'winners',winners);
end $$;
revoke all on function public.popcorn_night from public,anon;
grant execute on function public.popcorn_night to authenticated;
alter table popcorn_private.connections add column event_id uuid default gen_random_uuid();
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
 select t.id,p.handle,t.title,t.note,t.score,t.created_at,t.author=me as mine,t.recipient is not null as direct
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

