#!/usr/bin/env python3
"""One pending-wait projection for reply context and turn-end inbox coverage."""
from concurrent.futures import ThreadPoolExecutor
import json
from html.parser import HTMLParser
from pathlib import Path
import subprocess
import sys

REVIEW_LOOKUPS = 8


class InboxHTML(HTMLParser):
    """Read identity from the rendered decision forms, not incidental page text."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.forms = {}
        self.current = None

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag != 'form' or 'data-meta' not in attrs:
            return
        try:
            meta = json.loads(attrs['data-meta'])
            self.current = (meta['project'], meta['question'], meta['task'], meta.get('key') or 'default')
            self.forms[self.current] = []
        except (ValueError, TypeError, KeyError):
            return

    def handle_endtag(self, tag):
        if tag == 'form':
            self.current = None

    def handle_data(self, data):
        if self.current is not None:
            self.forms[self.current].append(data)

    def contains(self, identity, question):
        if identity not in self.forms:
            return False
        shown = ' '.join(' '.join(self.forms[identity]).split())
        expected = [question['title'], question.get('context', '')]
        expected.extend(option.get(field, '') for option in question.get('options', []) for field in ('value', 'label', 'detail', 'preview'))
        return all(' '.join(plain(text).split()) in shown for text in expected)


class PlainText(HTMLParser):
    """Keep all human-readable card context while discarding markup."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []

    def handle_data(self, data):
        if data.strip():
            self.parts.append(data.strip())


def plain(text):
    parser = PlainText()
    parser.feed(text)
    return ' '.join(parser.parts)


def pr_review_allows_merge(url):
    if not url.startswith('https://github.com/'):
        return True
    result = subprocess.run(['gh', 'pr', 'view', url, '--json', 'reviewDecision'], capture_output=True, text=True)
    if result.returncode:
        raise ValueError(result.stderr.strip())
    return json.loads(result.stdout)['reviewDecision'] in ('APPROVED', '', None)


def pr_review(url):
    """Whether a PR may be offered for landing, and why that could not be read."""
    try:
        return pr_review_allows_merge(url), ''
    except (OSError, ValueError, KeyError, TypeError) as error:
        return False, error_text('PR review decision could not be read for ' + url + ': ' + str(error))


def ready_to_land(task):
    state = task['current_state']['state']
    finished = state == 'done' or (state == 'unknown' and task['paths']['status_log']['last_event']['state'] == 'done')
    return finished and task['hints']['needs_landing_approval']


def pending(snapshot):
    records = {row['id']: row for row in snapshot['backlog']['records'] if row.get('structured')}
    waits = {}
    live_tasks = set()
    urls = list(dict.fromkeys(task['pr']['url'] for task in snapshot['tasks'] if task['pr']['url'] and ready_to_land(task)))
    with ThreadPoolExecutor(REVIEW_LOOKUPS) as pool:
        pr_reviews = dict(zip(urls, pool.map(pr_review, urls)))
    for task in snapshot['tasks']:
        task_id = task['id']
        row = records.get(task_id, {})
        if task['current_state']['state'] == 'failed':
            continue
        live_tasks.add(task_id)
        for decision in task['hints']['open_decisions']:
            if decision['verb'] == 'needs-decision':
                waits[task_id, decision['key']] = {'task': task_id, 'key': decision['key'], 'summary': decision['summary']}
        url = task['pr']['url']
        if ready_to_land(task) and (not url or pr_reviews[url][0]):
            waits[task_id, 'merge-go'] = {'task': task_id, 'key': 'merge-go', 'summary': (row.get('title') or task_id) + ': ready to land; approval is pending. ' + (url or 'Ready local branch.')}
    for row in records.values():
        if not row.get('captain_actionable'):
            continue
        origin, key = row['decision_origin'], row['decision_key']
        if origin not in live_tasks:
            continue
        waits[origin, key] = {'task': origin, 'key': key, 'summary': row['title'] + ': ' + row['hold_reason']}
    return list(waits.values()), [error for allowed, error in pr_reviews.values() if error]


def projection(snapshot, data):
    waits, errors = pending(snapshot)
    inbox = data / 'lavish/decisions'
    try:
        cards = json.loads((inbox / 'inbox.json').read_text())
        rendered = InboxHTML()
        rendered.feed((inbox / 'inbox.html').read_text())
    except (OSError, ValueError):
        cards, rendered = {}, InboxHTML()
    for wait in waits:
        wait['card'] = None
        for project, questions in cards.items():
            for question in questions:
                identity = (project, question.get('id'), question.get('task'), question.get('key') or 'default')
                if not question.get('answer') and identity[2:] == (wait['task'], wait['key']) and rendered.contains(identity, question):
                    wait['card'] = {'project': project, **question}
    return waits, errors


def context(waits, errors):
    lines = list(errors)
    if waits:
        lines.append(f'OPEN QUESTIONS AND GO-WAITS ({len(waits)}) - restate every unanswered question and approval wait in each reply to the captain.')
    for wait in waits:
        lines.append(f'- {wait["task"]} [key={wait["key"]}]: {wait["summary"]}')
        card = wait['card']
        if not card:
            lines.append('  MISSING INBOX CARD: add and render this task/key in the one decision inbox before ending the turn.')
            continue
        lines.append(f'  Inbox {card["project"]} {card["id"]}: {plain(card["title"])}')
        lines.append('  ' + plain(card.get('context', '')))
        for option in card.get('options', []):
            recommended = ' (recommended)' if option.get('recommended') else ''
            lines.append(f'  {option["value"]}: {option["label"]}{recommended}. {plain(option.get("detail", ""))} {plain(option.get("preview", ""))}')
    return '\n'.join(lines)


def load_waits(data):
    result = subprocess.run([str(Path(__file__).with_name('fm-fleet-snapshot.sh')), '--pending-waits'], capture_output=True, text=True)
    if result.returncode:
        raise ValueError('pending waits could not be read; restore the fleet view before ending the turn. ' + result.stderr.strip())
    return projection(json.loads(result.stdout), data)


def error_text(error):
    return f'DECISION INBOX: pending waits could not be verified: {error}. Repair the inbox records before ending the turn.'


def context_for_home(data):
    try:
        return context(*load_waits(data))
    except (OSError, ValueError, KeyError, TypeError) as error:
        return error_text(error)


def main():
    command, data = sys.argv[1], Path(sys.argv[2])
    waits, errors = load_waits(data)
    if command == 'context':
        text = context(waits, errors)
        if text:
            print(text)
        return 2 if errors else 0
    elif errors:
        print(context(waits, errors), file=sys.stderr)
        return 2
    elif any(not wait['card'] for wait in waits):
        print('TURN CANNOT END YET - a pending question or approval wait has no rendered decision inbox card.\n' + context(waits, errors), file=sys.stderr)
        return 2
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, TypeError) as error:
        print(error_text(error), file=sys.stderr)
        sys.exit(2)
