#!/usr/bin/env python3
"""Create external integration secrets without putting values in argv or Git."""
import getpass
import json
import secrets
import subprocess


def apply(resource):
    subprocess.run(['kubectl', 'apply', '-f', '-'],
                   input=json.dumps(resource), text=True, check=True)


def secret(name, data):
    apply({'apiVersion': 'v1', 'kind': 'Secret',
           'metadata': {'name': name, 'namespace': 'observability'},
           'type': 'Opaque', 'stringData': data})


if __name__ == '__main__':
    print('Contexto Kubernetes selecionado:')
    subprocess.run(['kubectl', 'config', 'current-context'], check=True)
    nr = getpass.getpass('New Relic ingest license key: ').strip()
    slack = getpass.getpass('Slack incoming webhook URL: ').strip()
    password = getpass.getpass('Senha do administrador Grafana (mínimo 12 caracteres): ')
    if not nr or not slack.startswith('https://hooks.slack.com/') or len(password) < 12:
        raise SystemExit('Valores ausentes ou inválidos; nada foi aplicado.')
    apply({'apiVersion': 'v1', 'kind': 'Namespace', 'metadata': {'name': 'observability'}})
    secret('observability-integrations', {
        'new-relic-license-key': nr,
        'slack-webhook-url': slack, 'self-healing-token': secrets.token_urlsafe(48)})
    secret('grafana-admin', {'admin-user': 'admin', 'admin-password': password})
    print('Secrets configurados. Se os pods já existirem, reinicie otel-gateway e self-healing para ler os novos valores.')
