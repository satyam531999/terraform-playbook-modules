resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${var.name_prefix}-app"
  retention_in_days = 14

  tags = var.tags
}

locals {
  image_reference        = element(reverse(split("/", var.container_image)), 0)
  app_version            = try(element(split(":", local.image_reference), 1), "latest")
  app_env                = lookup(var.tags, "env", var.name_prefix)
  # Keep this flag plan-time deterministic. Secret ARN may be unknown during first plan
  # after destroy because it is created in the same apply.
  dynatrace_otel_enabled = var.enable_dynatrace_otel

  app_container = {
    name      = "app"
    image     = var.container_image
    essential = true
    portMappings = [
      {
        containerPort = var.container_port
        hostPort      = var.container_port
        protocol      = "tcp"
      }
    ]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-region        = var.aws_region
        awslogs-group         = aws_cloudwatch_log_group.app.name
        awslogs-stream-prefix = "ecs"
      }
    }
    environment = concat([
      {
        name  = "APP_NAME"
        value = "observable-demo-app"
      },
      {
        name  = "APP_ENV"
        value = local.app_env
      },
      {
        name  = "APP_VERSION"
        value = local.app_version
      },
      {
        name  = "APP_IMAGE"
        value = var.container_image
      }
      ], local.dynatrace_otel_enabled ? [
      {
        name  = "OTEL_SERVICE_NAME"
        value = "observable-demo-app"
      },
      {
        name  = "OTEL_EXPORTER_OTLP_ENDPOINT"
        value = trimsuffix(var.dynatrace_otlp_endpoint, "/")
      },
      {
        name  = "OTEL_EXPORTER_OTLP_PROTOCOL"
        value = "http/protobuf"
      },
      {
        name  = "OTEL_TRACES_EXPORTER"
        value = "otlp"
      },
      {
        name  = "OTEL_METRICS_EXPORTER"
        value = "otlp"
      },
      {
        name  = "OTEL_LOGS_EXPORTER"
        value = "none"
      },
      {
        name  = "OTEL_RESOURCE_ATTRIBUTES"
        value = "deployment.environment=${local.app_env},service.version=${local.app_version}"
      }
    ] : [])
    secrets = local.dynatrace_otel_enabled ? [
      {
        name      = "DT_API_TOKEN"
        valueFrom = var.dynatrace_secret_arn
      }
    ] : []
  }
}

resource "aws_security_group" "alb" {
  name        = "${var.name_prefix}-alb-sg"
  description = "Allow HTTP inbound"
  vpc_id      = var.vpc_id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = var.tags
}

resource "aws_security_group" "service" {
  name        = "${var.name_prefix}-svc-sg"
  description = "Allow traffic from ALB"
  vpc_id      = var.vpc_id

  ingress {
    from_port       = var.container_port
    to_port         = var.container_port
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = var.tags
}

resource "aws_lb" "app" {
  name               = "${var.name_prefix}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = var.public_subnet_ids

  tags = var.tags
}

resource "aws_lb_target_group" "app" {
  name        = substr("${var.name_prefix}-tg", 0, 32)
  port        = var.container_port
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = var.vpc_id

  health_check {
    path                = "/health"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    matcher             = "200-399"
  }

  tags = var.tags
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

resource "aws_ecs_cluster" "this" {
  name = "${var.name_prefix}-cluster"

  tags = var.tags
}

data "aws_iam_policy_document" "ecs_task_execution_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ecs_task_execution" {
  name               = "${var.name_prefix}-ecs-exec-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_execution_assume.json

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution" {
  role       = aws_iam_role.ecs_task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "ecs_task_execution_dynatrace" {
  count = local.dynatrace_otel_enabled ? 1 : 0

  statement {
    sid     = "DynatraceTokenSecretRead"
    effect  = "Allow"
    actions = ["secretsmanager:GetSecretValue"]
    resources = [
      var.dynatrace_secret_arn
    ]
  }
}

resource "aws_iam_role_policy" "ecs_task_execution_dynatrace" {
  count  = local.dynatrace_otel_enabled ? 1 : 0
  name   = "${var.name_prefix}-ecs-exec-dynatrace"
  role   = aws_iam_role.ecs_task_execution.id
  policy = data.aws_iam_policy_document.ecs_task_execution_dynatrace[0].json
}

resource "aws_ecs_task_definition" "app" {
  family                   = "${var.name_prefix}-task"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = aws_iam_role.ecs_task_execution.arn

  container_definitions = jsonencode([local.app_container])

  tags = var.tags
}

resource "aws_ecs_service" "app" {
  name            = "${var.name_prefix}-service"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = var.desired_count
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = var.private_subnet_ids
    security_groups  = [aws_security_group.service.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = "app"
    container_port   = var.container_port
  }

  deployment_minimum_healthy_percent = 50
  deployment_maximum_percent         = 200

  depends_on = [aws_lb_listener.http]

  tags = var.tags
}