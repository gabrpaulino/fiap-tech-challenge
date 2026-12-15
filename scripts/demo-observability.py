#!/usr/bin/env python3
"""Create a demo flag/rule and print the trace ID of an evaluation.
Run with port-forwards described in docs/FASE4_OBSERVABILIDADE.md.
"""
import getpass
import json
import secrets
import time
import urllib.request


def request(port, path, key, data=None, traceparent=None):
    headers = {'Authorization': 'Bearer ' + key, 'Content-Type': 'application/json'}
    if traceparent:
        headers['traceparent'] = traceparent
    req = urllib.request.Request(
        f'http://127.0.0.1:{port}{path}', headers=headers,
        data=json.dumps(data).encode() if data is not None else None,
    )
    with urllib.request.urlopen(req, timeout=15) as response:
        return json.load(response)


if __name__ == '__main__':
    key = getpass.getpass('SERVICE_API_KEY válida (a mesma configurada no evaluation): ')
    name = 'otel-demo-' + str(int(time.time()))
    request(8002, '/flags', key, {'name': name, 'is_enabled': True, 'description': 'Demonstração Fase 4'})
    request(8003, '/rules', key, {'flag_name': name, 'rules': {'type': 'PERCENTAGE', 'value': 100}})
    trace_id = secrets.token_hex(16)
    parent = f'00-{trace_id}-{secrets.token_hex(8)}-01'
    result = request(8004, f'/evaluate?user_id=demo&flag_name={name}', key, traceparent=parent)
    print(json.dumps({'flag': name, 'trace_id': trace_id, 'response': result}, indent=2))
    print('Aguarde o consumo SQS e busque esse trace_id no New Relic.')
