-- Private Realtime channels only. No table or file storage required.
begin;
drop policy if exists l1_transfer_v2_read on realtime.messages;
drop policy if exists l1_transfer_v2_send on realtime.messages;
create policy l1_transfer_v2_read on realtime.messages for select to authenticated
using (extension in ('presence','broadcast')
  and (select realtime.topic()) = 'l1ft:v2:' || (select auth.uid())::text);
create policy l1_transfer_v2_send on realtime.messages for insert to authenticated
with check (extension in ('presence','broadcast')
  and (select realtime.topic()) = 'l1ft:v2:' || (select auth.uid())::text);
commit;
