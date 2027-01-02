"""Preserve local app URLs and replace the two migrated cards with agent controls."""
import json
from pathlib import Path

path = Path('/opt/dev/web-apps/homelab-dashboard/services.json')
items = [x for x in json.loads(path.read_text()) if x['id'] not in ('media','stats','hermes','openclaw')]
for name, units in [('Hermes', ['hermes-gateway', 'hermes-dashboard']), ('OpenClaw', ['openclaw-gateway'])]:
    services = [u + '.service' for u in units]
    items.append(dict(id=name.lower(), name=name, blurb='Local ' + name + ' services',
                      url=None, target=None, unit=services[0], units=services,
                      lights=[dict(id=u, name=u.split('-')[-1].title(), unit=u + '.service') for u in units]))
path.write_text(json.dumps(items, indent=2) + '\n')
