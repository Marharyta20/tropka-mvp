-- Three `security definer` functions were reachable over the REST API by anyone,
-- signed in or not. Two of them are trigger bodies that were never meant to be
-- called directly at all; the third should need an account.
--
-- Revoking EXECUTE does not stop a trigger from firing: a trigger runs as the
-- table's owner, not as the caller. It only closes the /rest/v1/rpc/... door.

-- Trigger bodies. Nobody calls these by hand.
revoke all on function public.notify_route_author_of_review() from public, anon, authenticated;
revoke all on function public.sync_route_completed_count() from public, anon, authenticated;

-- Counting a place view is something a signed-in app does. Left open to `anon`,
-- it is a free counter for anybody holding the publishable key.
revoke all on function public.record_place_view(bigint) from public, anon;
grant execute on function public.record_place_view(bigint) to authenticated;
