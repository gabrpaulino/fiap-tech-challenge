package main

import (
	"context"
	"github.com/aws/aws-sdk-go/aws"
	"github.com/aws/aws-sdk-go/aws/credentials"
	"github.com/aws/aws-sdk-go/aws/session"
	"github.com/aws/aws-sdk-go/service/sqs"
	"go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp"
	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/propagation"
	"go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/sdk/trace/tracetest"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestDownstreamHTTPAndSQSKeepTrace(t *testing.T) {
	tp := trace.NewTracerProvider(trace.WithSyncer(tracetest.NewInMemoryExporter()))
	old := otel.GetTracerProvider()
	otel.SetTracerProvider(tp)
	defer otel.SetTracerProvider(old)
	otel.SetTextMapPropagator(propagation.TraceContext{})
	ctx, parent := otel.Tracer("test").Start(context.Background(), "evaluate")
	defer parent.End()
	expected := parent.SpanContext().TraceID().String()
	downstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.Contains(r.Header.Get("traceparent"), expected) {
			t.Error("HTTP trace context lost")
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"name":"test","is_enabled":true}`)
	}))
	defer downstream.Close()
	app := App{FlagServiceURL: downstream.URL, HttpClient: &http.Client{Transport: otelhttp.NewTransport(http.DefaultTransport)}}
	if _, err := app.fetchFlag(ctx, "test"); err != nil {
		t.Fatal(err)
	}
	seen := false
	queue := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		if !strings.Contains(string(body), expected) {
			t.Errorf("SQS trace context lost: %s", body)
		}
		seen = true
		w.Header().Set("Content-Type", "application/x-amz-json-1.0")
		_, _ = io.WriteString(w, `{"MessageId":"test"}`)
	}))
	defer queue.Close()
	sess := session.Must(session.NewSession(&aws.Config{Region: aws.String("us-east-1"), Endpoint: aws.String(queue.URL), Credentials: credentials.NewStaticCredentials("test", "test", "")}))
	app.SqsSvc = sqs.New(sess)
	app.SqsQueueURL = queue.URL + "/queue"
	app.sendEvaluationEvent(ctx, "user", "test", true)
	if !seen {
		t.Fatal("SQS request was not sent")
	}
}
