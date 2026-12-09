import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("parse_config", Path(__file__).with_name("write-parse-config.py"))
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class ParseConfigurationTests(unittest.TestCase):
    def settings(self, **overrides):
        return {
            "REPORTED_PARSE_SERVER_URL": "https://production.example/parse",
            "REPORTED_PARSE_APPLICATION_ID": "original-app-id",
            "REPORTED_PARSE_JAVASCRIPT_KEY": "test-client-key",
            **overrides,
        }

    def test_debug_uses_https_test_server_and_original_credentials(self):
        result = module.configuration(self.settings(CONFIGURATION="Debug"), "")
        self.assertEqual(result["REPORTED_PARSE_SERVER_URL"], "https://testparse.rprtd.app/parse")
        self.assertEqual(result["REPORTED_PARSE_APPLICATION_ID"], "original-app-id")
        self.assertEqual(result["REPORTED_PARSE_JAVASCRIPT_KEY"], "test-client-key")

    def test_release_ignores_debug_override(self):
        result = module.configuration(self.settings(CONFIGURATION="Release", REPORTED_DEBUG_PARSE_SERVER_URL="https://debug.example/parse"), "")
        self.assertEqual(result["REPORTED_PARSE_SERVER_URL"], "https://production.example/parse")

    def test_debug_override_supports_local_properties(self):
        result = module.configuration(self.settings(CONFIGURATION="Debug"), "REPORTED_DEBUG_PARSE_SERVER_URL=https://local.example/parse")
        self.assertEqual(result["REPORTED_PARSE_SERVER_URL"], "https://local.example/parse")

    def test_environment_debug_override_wins(self):
        result = module.configuration(self.settings(CONFIGURATION="Debug", REPORTED_DEBUG_PARSE_SERVER_URL="https://env.example/parse"), "REPORTED_DEBUG_PARSE_SERVER_URL=https://local.example/parse")
        self.assertEqual(result["REPORTED_PARSE_SERVER_URL"], "https://env.example/parse")

    def test_blank_debug_override_rejected(self):
        with self.assertRaises(ValueError):
            module.configuration(self.settings(CONFIGURATION="Debug", REPORTED_DEBUG_PARSE_SERVER_URL=" "), "")


if __name__ == "__main__":
    unittest.main()
