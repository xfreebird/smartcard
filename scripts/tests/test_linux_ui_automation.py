"""The waiting helper of the GNOME UI journeys, checked without a desktop."""
import importlib.util
import sys
import types
import unittest
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[2]


class GError(Exception):
    pass


class Context:
    def pending(self):
        return False

    def iteration(self, _block):
        return False


def helper():
    """linux/scripts/ui_automation.py with stand-ins for the AT-SPI modules, which exist on a Linux desktop only."""
    glib = types.SimpleNamespace(GError=GError, MainContext=types.SimpleNamespace(default=Context))
    repository = types.ModuleType('gi.repository')
    repository.GLib = glib
    modules = {'pyatspi': types.ModuleType('pyatspi'), 'gi': types.ModuleType('gi'), 'gi.repository': repository}
    spec = importlib.util.spec_from_file_location('ui_automation_under_test', REPO / 'linux/scripts/ui_automation.py')
    module = importlib.util.module_from_spec(spec)
    with mock.patch.dict(sys.modules, modules):
        spec.loader.exec_module(module)
    return module


class Running:
    def poll(self):
        return None


class Exited:
    def poll(self):
        return 1


class WaitTests(unittest.TestCase):
    def setUp(self):
        self.ui = helper()
        sleep = mock.patch.object(self.ui.time, 'sleep')
        sleep.start()
        self.addCleanup(sleep.stop)

    def test_a_window_that_changes_while_it_is_read_is_asked_again(self):
        """GTK rebuilt a row between two reads: the journey failed instead of waiting (CI, 2 January 2027)."""
        answers = [GError('No such interface org.a11y.atspi.Accessible'), None, 'row']

        def predicate():
            answer = answers.pop(0)
            if isinstance(answer, Exception):
                raise answer
            return answer

        self.assertEqual(self.ui.wait(predicate, 'format applied', Running()), 'row')
        self.assertEqual(answers, [])

    def test_a_state_that_never_comes_still_times_out(self):
        def gone():
            raise GError('gone')

        with self.assertRaisesRegex(AssertionError, 'Timed out: format applied'):
            self.ui.wait(gone, 'format applied', Running(), timeout=0.05)

    def test_other_errors_and_an_exited_app_are_not_waited_out(self):
        def broken():
            raise ValueError('a fault of the journey itself')

        with self.assertRaises(ValueError):
            self.ui.wait(broken, 'format applied', Running())
        with self.assertRaisesRegex(AssertionError, 'App exited during format applied'):
            self.ui.wait(lambda: True, 'format applied', Exited())


if __name__ == '__main__':
    unittest.main()
