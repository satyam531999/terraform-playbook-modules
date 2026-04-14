resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${var.name_prefix}-app"
  retention_in_days = 14

  tags = var.tags
}

resource "aws_cloudwatch_log_group" "oneagent" {
  name              = "/ecs/${var.name_prefix}-oneagent"
  retention_in_days = 14

  tags = var.tags
}

locals {
  image_reference = element(reverse(split("/", var.container_image)), 0)
  app_version     = try(element(split(":", local.image_reference), 1), "latest")
  app_env         = lookup(var.tags, "env", var.name_prefix)
  dynatrace_enabled = var.enable_oneagent_sidecar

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
      ], local.dynatrace_enabled ? [
      {
        name  = "LD_PRELOAD"
        value = "/opt/dynatrace/oneagent/agent/lib64/liboneagentproc.so"
      }
    ] : [])
    mountPoints = local.dynatrace_enabled ? [
      {
        sourceVolume  = "oneagent"
        containerPath = "/opt/dynatrace/oneagent"
        readOnly      = true
      }
    ] : []
    dependsOn = local.dynatrace_enabled ? [
      {
        containerName = "oneagent"
        condition     = "START"
      }
    ] : []
  }

  oneagent_container = {
    name      = "oneagent"
    image     = var.oneagent_image
    essential = false
    secrets = [
      {
        name      = "DT_API_TOKEN"
        valueFrom = var.dynatrace_secret_arn
      },
      {
        name      = "DT_API_URL"
        valueFrom = var.dynatrace_api_url_parameter
      }
    ]
    mountPoints = [
      {
        sourceVolume  = "oneagent"
        containerPath = "/opt/dynatrace/oneagent"
      }
    ]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-region        = var.aws_region
        awslogs-group         = aws_cloudwatch_log_group.oneagent.name
        awslogs-stream-prefix = "ecs"
      }
    }
  }

  task_containers = local.dynatrace_enabled ? concat([local.oneagent_container], [local.app_container]) : [local.app_container]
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

resource "aws_iam_role" "ecs_task" {
  name               = "${var.name_prefix}-ecs-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_execution_assume.json

  tags = var.tags
}

data "aws_iam_policy_document" "ecs_task_dynatrace" {
  count = local.dynatrace_enabled ? 1 : 0

  statement {
    sid     = "DynatraceTokenSecretRead"
    effect  = "Allow"
    actions = ["secretsmanager:GetSecretValue"]
    resources = [
      var.dynatrace_secret_arn
    ]
  }

  statement {
    sid     = "DynatraceApiUrlRead"
    effect  = "Allow"
    actions = ["ssm:GetParameter"]
    resources = [
      "arn:aws:ssm:${var.aws_region}:*:parameter${var.dynatrace_api_url_parameter}"
    ]
  }
}

resource "aws_iam_role_policy" "ecs_task_dynatrace" {
  count  = local.dynatrace_enabled ? 1 : 0
  name   = "${var.name_prefix}-ecs-task-dynatrace"
  role   = aws_iam_role.ecs_task.id
  policy = data.aws_iam_policy_document.ecs_task_dynatrace[0].json
}

resource "aws_ecs_task_definition" "app" {
  family                   = "${var.name_prefix}-task"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = aws_iam_role.ecs_task_execution.arn
  task_role_arn            = aws_iam_role.ecs_task.arn

  dynamic "volume" {
    for_each = local.dynatrace_enabled ? [1] : []

    content {
      name = "oneagent"
    }
  }

  container_definitions = jsonencode(local.task_containers)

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