-- Rename the five seeded placeholder rooms in place so keys, sessions,
-- custody history and audit records remain attached to the same room IDs.
begin;

update public.rooms as room
set display_name = names.new_name
from (values
  ('MR-1', 'PRP ANNEXE 304-A'),
  ('MR-2', 'PRP ANNEXE 304-B'),
  ('MR-3', 'PRP ANNEXE 304-C'),
  ('MR-4', 'NMR-1'),
  ('MR-5', 'NMR-2')
) as names(old_name, new_name)
where room.display_name = names.old_name;

commit;
