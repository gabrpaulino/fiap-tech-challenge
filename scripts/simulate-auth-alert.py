#!/usr/bin/env python3
"""LAB ONLY: emits synthetic auth metrics and triggers real incident integrations."""
import time
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.metrics import MeterProvider
from opentelemetry.sdk.metrics.export import PeriodicExportingMetricReader
from opentelemetry.exporter.otlp.proto.http.metric_exporter import OTLPMetricExporter

if __name__ == '__main__':
    print('LABORATÓRIO: dispara alerta, notifica Slack e reinicia auth neste cluster.')
    if input('Digite SIMULAR para continuar: ') != 'SIMULAR':
        raise SystemExit('Cancelado')
    provider = MeterProvider(
        resource=Resource.create({'service.name': 'auth-service',
                                  'service.instance.id': 'incident-drill',
                                  'deployment.environment': 'laboratory'}),
        metric_readers=[PeriodicExportingMetricReader(
            OTLPMetricExporter(endpoint='http://127.0.0.1:4318/v1/metrics'),
            export_interval_millis=5000)],
    )
    counter = provider.get_meter('incident-drill').create_counter('tm.http.requests')
    try:
        for status, duration in [(503, 12 * 60), (200, 10 * 60)]:
            print(f'Emitindo HTTP {status} durante {duration // 60} minutos...', flush=True)
            deadline = time.monotonic() + duration
            while time.monotonic() < deadline:
                counter.add(20, {'http.route': '/validate', 'http.status_code': status})
                time.sleep(1)
    finally:
        provider.shutdown()
