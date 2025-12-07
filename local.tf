locals{
    tags={
        project = var.project
        environment = var.environment
        terraform = true
    }
    private_subnet_id = split(",",data.aws_ssm_parameter.private_subnet_ids.value)[0]
    public_subnet_id = split(",",data.aws_ssm_parameter.public_subnet_ids.value)[0]
}