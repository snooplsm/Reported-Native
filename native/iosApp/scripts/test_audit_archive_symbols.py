import unittest
from audit_archive_symbols import empty_text_section, linked_frameworks, matches, parse_uuids


class ArchiveSymbolTests(unittest.TestCase):
    def test_uuid_parsing_and_architecture(self):
        self.assertEqual(parse_uuids("UUID: abcd-1234 (arm64) /x"), {("ABCD-1234", "arm64")})

    def test_exact_build_matches(self):
        self.assertTrue(matches({("A", "arm64")}, {("A", "arm64"), ("B", "x86_64")}))

    def test_wrong_build_and_wrong_arch_rejected(self):
        self.assertFalse(matches({("A", "arm64")}, {("B", "arm64")}))
        self.assertFalse(matches({("A", "arm64")}, {("A", "x86_64")}))

    def test_empty_symbols_not_accepted(self):
        self.assertFalse(matches(set(), set()))
        self.assertFalse(matches({("A", "arm64")}, set()))

    def test_linked_frameworks_not_system_frameworks(self):
        self.assertEqual(linked_frameworks("\t@rpath/CLiteRTLM.framework/CLiteRTLM (0)\n\t/System/Library/Frameworks/UIKit.framework/UIKit"), {"CLiteRTLM"})

    def test_only_proven_empty_code_is_a_placeholder(self):
        section = "sectname __text\n segname __TEXT\n addr 0x4000\n size "
        self.assertTrue(empty_text_section(section + "0x0"))
        self.assertFalse(empty_text_section(section + "0x10"))
        self.assertFalse(empty_text_section("unreadable binary"))


if __name__ == "__main__":
    unittest.main()
