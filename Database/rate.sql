create function public.popcorn_rate(payload jsonb, previous timestamptz, film text, idx integer)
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
 insert into popcorn_private.posts(author,title,score,note) values(me,film,(r->>'score')::numeric,note_value);
 return jsonb_build_object('stamp',stamp,'circle',public.popcorn_social('read'));
end $$;
revoke all on function public.popcorn_rate from public,anon;
grant execute on function public.popcorn_rate to authenticated;
