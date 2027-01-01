#!/usr/bin/env python3
"""Tests for patch_rules.py. Run:

    python3 -I tools/ground_truth/test_patch_rules.py
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import patch_rules as pr  # noqa: E402

PAGES = {'note': ('dulfy', '2014-07-01', 'http://example.test/note'), 'later': ('fandom', '2015-10-21', 'http://example.test/later')}


def rule(topic='Vendors', page='note', quote='at the moment of sale', state='open', where=''):
    return (topic, page, 'The price stays.', quote, state, where)


class Problems(unittest.TestCase):
    def found(self, *rules, text='Set\nat the  moment of Sale.'):
        return pr.problems(rules, PAGES, lambda page: text)

    def test_a_quote_that_is_on_its_page_is_fine_whatever_its_spaces_and_case(self):
        self.assertEqual(self.found(rule()), ([], 1))

    def test_typographic_quotes_do_not_matter(self):
        self.assertEqual(self.found(rule(quote="player's sale"), text='a player\u2019s sale'), ([], 1))

    def test_a_quote_that_is_not_on_its_page_is_told(self):
        self.assertIn('not on the page', self.found(rule(quote='something else'))[0][0])

    def test_a_page_that_is_not_cached_checks_nothing(self):
        self.assertEqual(self.found(rule(), text=None), ([], 0))

    def test_an_unknown_topic_state_or_page_is_told(self):
        for bad in (rule(topic='Weather'), rule(state='done'), rule(page='none')):
            self.assertIn('unknown', self.found(bad)[0][0])

    def test_a_compared_rule_says_where(self):
        self.assertIn('where', self.found(rule(state='as stated'))[0][0])

    def test_a_rule_twice_and_a_long_quote_are_told(self):
        self.assertIn('twice', self.found(rule(), rule())[0][0])
        long = ' '.join(['word'] * 19)
        self.assertIn('short quote', self.found(rule(quote=long), text=long)[0][0])


class List(unittest.TestCase):
    def test_the_list_itself_has_no_problem(self):
        self.assertEqual(pr.problems(pr.RULES, pr.PAGES, pr.cached_text)[0], [])

    def test_every_page_named_is_used(self):
        self.assertEqual({r[1] for r in pr.RULES}, set(pr.PAGES))


class Page(unittest.TestCase):
    def test_rows_stand_under_their_topic_by_date_and_the_states_are_counted(self):
        text = pr.page([rule(page='later', quote='new'), rule(quote='old', state='as stated', where='`Vendor`')], PAGES)
        self.assertIn('2 rules: 1 as stated, 1 open.', text)
        self.assertLess(text.index('"old" | as stated | `Vendor` |'), text.index('"new" | open | - |'))
        self.assertNotIn('## Instances', text)


if __name__ == '__main__':
    unittest.main()
