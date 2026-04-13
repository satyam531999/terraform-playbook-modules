# terraform-playbook-modules

Reusable, versioned Terraform modules shared by multiple infrastructure repositories.

## Available Modules

- modules/network
- modules/ecs_service
- modules/telemetry
- modules/rollout
- modules/dynatrace_integration

## Reserved Placeholder

- modules/lambda_function

The `lambda_function` directory exists only as a future placeholder and is not yet implemented.

## Purpose

This repo will hold only reusable building blocks. It should not contain environment stacks or account-specific deployments.

## Versioning Model

- Publish this repo with Git tags.
- Consume modules from application or platform repos using a pinned tag or commit SHA.
- Treat module input and output changes as versioned contract changes.

Example source reference:

```hcl
module "compute" {
	source = "git::ssh://git@github-personal/satyam531999/terraform-playbook-modules.git//modules/ecs_service?ref=v0.1.0"
}
```

## CI Scope

This repo validates each implemented module independently with backend-free Terraform commands.

## GitHub Publish Steps

After creating the remote repository, publish this repo with a standard first push:

```bash
git remote add origin git@github-personal:satyam531999/terraform-playbook-modules.git
git add .
git commit -m "Initialize terraform-playbook-modules repository"
git push -u origin main
```

Recommended first tag after the initial push:

```bash
git tag v0.1.0
git push origin v0.1.0
```

Application repositories should consume tagged module sources rather than floating branches.
