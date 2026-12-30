create schema if not exists popcorn_private;
revoke all on schema popcorn_private from public,anon,authenticated;
create table popcorn_private.people(
 id uuid primary key references auth.users on delete cascade,
 handle text unique not null check(handle ~ '^[a-z0-9_]{3,24}$'));
create table popcorn_private.connections(
 sender uuid references popcorn_private.people on delete cascade,
 recipient uuid references popcorn_private.people on delete cascade,
 accepted boolean not null default false, primary key(sender,recipient),check(sender<>recipient));
create unique index one_connection on popcorn_private.connections(least(sender,recipient),greatest(sender,recipient));
create table popcorn_private.posts(
 id bigint generated always as identity primary key,
 author uuid not null references popcorn_private.people on delete cascade,
 recipient uuid references popcorn_private.people on delete cascade,
 title text not null check(length(title) between 1 and 160),
 score numeric check(score between 0 and 10),note text not null check(length(note)<=3000),
 created_at timestamptz default now(), check((recipient is null)=(score is not null)));
create index posts_author on popcorn_private.posts(author,created_at desc);
create index posts_recipient on popcorn_private.posts(recipient);
alter table popcorn_private.people enable row level security;
alter table popcorn_private.connections enable row level security;
alter table popcorn_private.posts enable row level security;

create function public.popcorn_social(action text, handle text default '', film text default '', stars numeric default null, comment_text text default '', post_id bigint default null)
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
 select p.id,p.handle,case when c.accepted then 'friend' when c.sender=me then 'sent' else 'received' end as state
 from popcorn_private.connections c join popcorn_private.people p on p.id=case when c.sender=me then c.recipient else c.sender end
 where me in (c.sender,c.recipient)
 ), visible as (
 select t.id,p.handle,t.title,t.note,t.score,t.created_at,t.author=me as mine,t.recipient is not null as direct
 from popcorn_private.posts t join popcorn_private.people p on p.id=t.author
 where (t.author=me and t.recipient is null) or
 ((t.recipient is null or t.recipient=me) and t.author in (select id from contacts where state='friend'))
 order by t.id desc limit 100)
 select jsonb_build_object('handle',(select p.handle from popcorn_private.people p where p.id=me),
 'contacts',coalesce((select jsonb_agg(jsonb_build_object('handle',c.handle,'state',c.state)) from contacts c),'[]'),
 'posts',coalesce((select jsonb_agg(v order by v.id desc) from visible v),'[]')) into result;
 return result;
exception when unique_violation then raise exception 'Username taken. Try another.';
end $$;
revoke all on function public.popcorn_social from public,anon;
grant execute on function public.popcorn_social to authenticated;

create function public.popcorn_save(payload jsonb, previous timestamptz)
returns timestamptz language plpgsql security invoker set search_path='' as $$
declare stamp timestamptz;
begin
 if previous is null then
 insert into public.popcorn_backups(owner_id,library,updated_at) values(auth.uid(),payload,clock_timestamp()) on conflict do nothing returning updated_at into stamp;
 else
 update public.popcorn_backups set library=payload, updated_at=clock_timestamp()
 where owner_id=auth.uid() and updated_at=previous returning updated_at into stamp;
 end if;
 if stamp is null then raise exception 'Cloud library changed. Export your edits before reloading.'; end if;
 return stamp;
end $$;
revoke all on function public.popcorn_save from public,anon;
grant execute on function public.popcorn_save to authenticated;
