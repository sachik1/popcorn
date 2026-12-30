begin;do $$ declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); r uuid; j jsonb; arr text[]:=array['A','B','C','D','E','F'];begin
insert into auth.users(id,raw_user_meta_data) select i,jsonb_build_object('popcorn_username','test'||left(i::text,8)) from unnest(array[a,b]) i;
perform set_config('request.jwt.claim.sub',a::text,true);
r:=(public.popcorn_night('create',null,arr)->>'code')::uuid;
insert into popcorn_private.connections(sender,recipient) values(a,b);
perform set_config('request.jwt.claim.sub',b::text,true);
if public.popcorn_social('read')->'contacts'->0->>'event' is null then raise exception 'no request';end if;
perform public.popcorn_night('join',r,arr);
perform set_config('request.jwt.claim.sub',a::text,true);
perform public.popcorn_night('start',r);
for k in 1..2 loop
for i in 0..5 loop j:=public.popcorn_night('vote',r,null,i,i>0);end loop;
perform set_config('request.jwt.claim.sub',b::text,true);
end loop;
if j->'winners' is distinct from '["B","C","D","E","F"]'::jsonb then raise exception 'results %',j; end if;
update popcorn_private.connections set accepted=true where sender=a;
perform set_config('request.jwt.claim.sub',a::text,true);
j:=public.popcorn_rate('{"order":[1],"ratings":{"1":{"score":8,"categories":[8,9,7,10,5]}}}',null,'Past Lives (2023)',1);
j:=public.popcorn_rate('{"order":[1,2],"ratings":{"2":{"score":8,"categories":[6,7,8,9,10]}}}',(j->>'stamp')::timestamptz,'Perfect Days (2023)',2);
perform set_config('request.jwt.claim.sub',b::text,true);
j:=public.popcorn_top('test'||left(a::text,8));
if j->0->>'title' is distinct from 'Past Lives (2023)' or j->1->'breakdown'->>0 is distinct from '6' then raise exception 'wrong order %',j; end if;
end $$;rollback;select 'passed';
