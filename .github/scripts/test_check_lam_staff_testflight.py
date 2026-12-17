import unittest
from check_lam_staff_testflight import APP, only_owner, staff_group_ready
OWNER="owner"
GROUPS=f"/apps/{APP}/betaGroups?limit=200"
def group(i,auto=False,internal=True):
    return {"id":i,"attributes":{"isInternalGroup":internal,"hasAccessToAllBuilds":auto}}
def person(i,email="owner@example.test"):
    return {"id":i,"attributes":{"email":email}}
def data(groups,assigned=(),direct=(),members=None):
    rows={GROUPS:{"data":groups},"/builds/build/individualTesters?limit=200":{"data":list(direct)}}
    linked={g["id"] for g in assigned}
    for g in groups:
        rows[f"/betaGroups/{g['id']}/builds?limit=200"]={"data":[{"id":"build"}] if g["id"] in linked else []}
    for key,testers in (members or {}).items():
        rows[f"/betaGroups/{key}/betaTesters?limit=200"]={"data":testers}
    return rows

class AudienceTests(unittest.TestCase):
    def test_owner_only_in_group_and_direct(self):
        g=group("mine")
        rows=data([g],[g],[person("owner")],{"mine":[person("owner","OWNER@example.test")]})
        self.assertTrue(only_owner(rows.__getitem__,OWNER,"build"))
    def test_automatic_group_can_leak_before_assignment(self):
        rows=data([group("auto",auto=True)],members={"auto":[person("other","stranger@example.test")]})
        with self.assertRaisesRegex(ValueError,"automatic"): only_owner(rows.__getitem__,OWNER)
    def test_direct_outsider_denied(self):
        rows=data([],direct=[person("other","stranger@example.test")])
        with self.assertRaisesRegex(ValueError,"not limited"): only_owner(rows.__getitem__,OWNER,"build")
    def test_external_group_denied_even_with_no_members(self):
        g=group("external",internal=False)
        rows=data([g],[g])
        with self.assertRaisesRegex(ValueError,"external"): only_owner(rows.__getitem__,OWNER,"build")
    def test_no_assignment_not_installable(self):
        rows=data([group("future")])
        self.assertFalse(only_owner(rows.__getitem__,OWNER,"build"))
    def test_external_group_has_no_automatic_field(self):
        rows=data([{"id":"external","attributes":{"isInternalGroup":False}}])
        self.assertFalse(only_owner(rows.__getitem__,OWNER))
    def test_partial_pagination_fails_closed(self):
        rows={GROUPS:{"data":[],"links":{"next":"next-page"}}}
        with self.assertRaisesRegex(ValueError,"paginated"): only_owner(rows.__getitem__,OWNER)
    def test_unknown_distribution_setting_fails_closed(self):
        rows=data([{"id":"unknown","attributes":{"isInternalGroup":True}}])
        with self.assertRaisesRegex(ValueError,"incomplete"): only_owner(rows.__getitem__,OWNER)
    def test_duplicate_email_does_not_count_as_single_tester(self):
        rows=data([],direct=[person("one"),person("two")])
        with self.assertRaisesRegex(ValueError,"not limited"): only_owner(rows.__getitem__,OWNER,"build")
    def test_automatic_group_denied_even_if_owner_only(self):
        rows=data([group("auto",auto=True)],members={"auto":[person("owner")]})
        with self.assertRaisesRegex(ValueError,"automatic"): only_owner(rows.__getitem__,OWNER)
    def test_empty_automatic_group_reaches_nobody(self):
        rows=data([group("auto",auto=True)],members={"auto":[]})
        self.assertFalse(only_owner(rows.__getitem__,OWNER))
    def test_staff_group_must_be_manual_internal_owner_only(self):
        ok=data([group("staff")],members={"staff":[person("owner")]})
        self.assertTrue(staff_group_ready(ok.__getitem__,"staff",OWNER))
        auto=data([group("staff",auto=True)],members={"staff":[person("owner")]})
        with self.assertRaisesRegex(ValueError,"manual"): staff_group_ready(auto.__getitem__,"staff",OWNER)
        crowd=data([group("staff")],members={"staff":[person("owner"),person("other")]})
        with self.assertRaisesRegex(ValueError,"limited"): staff_group_ready(crowd.__getitem__,"staff",OWNER)
if __name__=="__main__": unittest.main()
