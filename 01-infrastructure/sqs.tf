resource "aws_sqs_queue" "toggle_master_queue" {
  name                      = "toggle_master_queue"
  receive_wait_time_seconds = 10
}

resource "aws_sqs_queue_policy" "toggle_master_queue_policy" {
  queue_url = aws_sqs_queue.toggle_master_queue.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = "*"
        Action    = "sqs:*"
        Resource  = aws_sqs_queue.toggle_master_queue.arn
      }
    ]
  })
}

resource "aws_iam_policy" "toggle_master_applications" {
  name        = "toggle-master-applications"
  description = "Permissoes SQS/DynamoDB para os microsservicos ToggleMaster"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "sqs:SendMessage",
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:ChangeMessageVisibility",
          "sqs:GetQueueAttributes",
          "sqs:GetQueueUrl",
        ]
        Resource = aws_sqs_queue.toggle_master_queue.arn
      },
      {
        Effect = "Allow"
        Action = [
          "dynamodb:PutItem",
          "dynamodb:GetItem",
          "dynamodb:UpdateItem",
          "dynamodb:DeleteItem",
          "dynamodb:Query",
          "dynamodb:Scan",
        ]
        Resource = aws_dynamodb_table.toggle_master_analytics.arn
      },
    ]
  })
}