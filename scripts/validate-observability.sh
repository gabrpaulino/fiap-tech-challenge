#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/sync-observability-artifacts.py --check
python3 - <<'PY'
import json
from pathlib import Path
import yaml
for pattern in ('observability/**/*.yaml', 'gitops/argocd/*.yaml', 'k8s/*.yaml'):
    for path in Path('.').glob(pattern):
        list(yaml.safe_load_all(path.read_text()))
cm = yaml.safe_load(Path('observability/resources/dashboard.yaml').read_text())
json.loads(cm['data']['togglemaster.json'])
for language, services in [('go', ['auth', 'evaluation']), ('py', ['flag', 'targeting', 'analytics'])]:
    files = [Path(f'toggle-master/{s}-service/telemetry.{language}').read_text() for s in services]
    assert len(set(files)) == 1, 'Telemetry helpers diverged'
print('YAML, dashboard JSON and shared build-context files: OK')
PY
render_dir=$(mktemp -d)
trap 'rm -rf "$render_dir"' EXIT
helm template monitoring kube-prometheus-stack --repo https://prometheus-community.github.io/helm-charts --version 69.8.2 -n observability -f observability/values/prometheus.yaml > "$render_dir/monitoring.yaml"
helm template loki loki --repo https://grafana.github.io/helm-charts --version 6.29.0 -n observability -f observability/values/loki.yaml > "$render_dir/loki.yaml"
for component in gateway agent; do
  helm template "otel-$component" opentelemetry-collector --repo https://open-telemetry.github.io/opentelemetry-helm-charts --version 0.117.0 -n observability -f "observability/values/otel-$component.yaml" > "$render_dir/$component.yaml"
done
python3 - "$render_dir" <<'PY'
import base64
import sys
from pathlib import Path
import yaml
root = Path(sys.argv[1])
for name in ('gateway', 'agent'):
    docs = yaml.safe_load_all((root / f'{name}.yaml').read_text())
    config = next(d for d in docs if d and d['kind'] == 'ConfigMap')['data']['relay']
    (root / f'{name}-config.yaml').write_text(config)
for d in yaml.safe_load_all((root / 'monitoring.yaml').read_text()):
    if d and d['kind'] == 'Secret' and 'alertmanager.yaml' in d.get('data', {}):
        (root / 'alertmanager.yaml').write_bytes(base64.b64decode(d['data']['alertmanager.yaml']))
PY
for component in gateway agent; do
  docker run --rm -e MY_POD_IP=127.0.0.1 -e K8S_NODE_NAME=test -e NEW_RELIC_LICENSE_KEY=validation-only \
    -v "$render_dir/$component-config.yaml:/config.yaml:ro" \
    otel/opentelemetry-collector-contrib:0.120.0 validate --config=/config.yaml
done
mkdir "$render_dir/secrets"
# Dummy URLs/keys are used for parsing only: amtool never sends notifications.
printf '%s' 'https://hooks.slack.com/services/validation/only/test' > "$render_dir/secrets/slack-webhook-url"
printf '%s' 'validation-only' > "$render_dir/secrets/self-healing-token"
docker run --rm --entrypoint /bin/amtool -v "$render_dir/alertmanager.yaml:/config.yaml:ro" \
  -v "$render_dir/secrets:/etc/alertmanager/secrets/observability-integrations:ro" \
  quay.io/prometheus/alertmanager:v0.28.1 check-config /config.yaml
