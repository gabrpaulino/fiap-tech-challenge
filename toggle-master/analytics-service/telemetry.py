"""OTLP instrumentation shared verbatim across independent Docker contexts."""
import atexit
import logging
import os
from opentelemetry import metrics, trace
from opentelemetry.sdk.resources import Resource
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.sdk.metrics import MeterProvider
from opentelemetry.sdk.metrics.export import PeriodicExportingMetricReader
from opentelemetry.sdk._logs import LoggerProvider, LoggingHandler
from opentelemetry.sdk._logs.export import BatchLogRecordProcessor
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
from opentelemetry.exporter.otlp.proto.http.metric_exporter import OTLPMetricExporter
from opentelemetry.exporter.otlp.proto.http._log_exporter import OTLPLogExporter
from opentelemetry.instrumentation.flask import FlaskInstrumentor
from opentelemetry.instrumentation.requests import RequestsInstrumentor


def setup_telemetry(service):
    if not os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT"):
        return
    resource = Resource.create({"service.name": service})
    provider = TracerProvider(resource=resource)
    provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))
    trace.set_tracer_provider(provider)
    meter = MeterProvider(resource=resource, metric_readers=[
        PeriodicExportingMetricReader(OTLPMetricExporter(), export_interval_millis=15000)
    ])
    metrics.set_meter_provider(meter)
    logger = LoggerProvider(resource=resource)
    logger.add_log_record_processor(BatchLogRecordProcessor(OTLPLogExporter()))
    logging.getLogger().addHandler(LoggingHandler(logger_provider=logger))
    atexit.register(logger.shutdown)
    RequestsInstrumentor().instrument()
    if service in ("flag-service", "targeting-service"):
        from opentelemetry.instrumentation.psycopg2 import Psycopg2Instrumentor
        Psycopg2Instrumentor().instrument()
    if service == "analytics-service":
        from opentelemetry.instrumentation.botocore import BotocoreInstrumentor
        # SQS propagation is explicit; botocore supplies DynamoDB dependency spans.
        BotocoreInstrumentor().instrument()


def instrument_app(app):
    from flask import request
    FlaskInstrumentor().instrument_app(app, excluded_urls=".*/health")
    counter = metrics.get_meter("togglemaster").create_counter("tm.http.requests")

    @app.after_request
    def observe(response):
        if request.path != "/health":
            route = str(request.url_rule) if request.url_rule else "unmatched"
            counter.add(1, {"http.route": route, "http.status_code": response.status_code})
            logging.getLogger("http").info("HTTP %s status=%s", route, response.status_code)
        return response
