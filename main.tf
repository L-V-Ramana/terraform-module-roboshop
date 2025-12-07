resource "aws_lb_target_group""common"{
    name = "${var.project}-${var.environment}-${var.component}"
    vpc_id = data.aws_ssm_parameter.vpc_id.value
    port = "${var.component}" == "frontend" ? 80 : 8080
    protocol = "HTTP"
     deregistration_delay = 120
    health_check {
      healthy_threshold = 2
      unhealthy_threshold = 3
      interval = 30
      matcher = "200-299"
      path = "${var.component}" == "frontend" ? "/":"/health"
      timeout = 15
    }
}

resource "aws_instance" "common"{
    
    ami = data.aws_ami.roboshop.id
    instance_type = "t3.micro"
    vpc_security_group_ids = [data.aws_ssm_parameter.sg_id.value]
    subnet_id = local.private_subnet_id #here we can also place the frontend in private because the front end alb is in public, 
                                        #so the frontend alb will hit the front end in priavte

    tags = merge(local.tags,
    {
        Name = "${var.project}-${var.environment}-${var.component}"
    })

}

resource "terraform_data""component"{
    triggers_replace = [
        aws_instance.common.id
    ]
 
  provisioner "file" {
      source = "bootstrap.sh"
      destination = "/tmp/${var.component}.sh"
    }
  
  connection{
        user = "ec2-user"
        password = "DevOps321"
        type = "ssh"
        host = aws_instance.common.private_ip
    }

    provisioner "remote-exec"{
        inline=[
            "chmod +x /tmp/${var.component}.sh",
            "sudo sh /tmp/${var.component}.sh ${var.component} ${var.environment}"
        ]
    }
}

resource "aws_ec2_instance_state""stopping"{
    instance_id = aws_instance.common.id
    state = "stopped"
    depends_on = [ terraform_data.component]
}

resource "aws_ami_from_instance" "capturing_ami" {
  name               = var.component
  source_instance_id = aws_instance.common.id
  depends_on = [ aws_ec2_instance_state.stopping ]
}

resource "terraform_data""delete-instance"{
    triggers_replace = [
        aws_instance.common.id
    ]

    provisioner "local-exec" {
        command = "aws ec2 terminate-instances --instance-ids ${aws_instance.common.id}"
    }

    depends_on = [aws_ami_from_instance.capturing_ami]
}

resource"aws_launch_template""template"{
    image_id = aws_ami_from_instance.capturing_ami.id
    instance_type = "t3.micro"
    vpc_security_group_ids = [var.security_groups]
    instance_initiated_shutdown_behavior = "terminate"
    update_default_version =true

    tag_specifications {
    resource_type = "volume"
   
        tags=merge(local.tags,{
                Name = "${var.project}-${var.environment}-${var.component}"
        }) 
  }

    tag_specifications {
    resource_type = "instance"

     
   tags=merge(local.tags,{
        Name = "${var.project}-${var.environment}-${var.component}"
   }) 
  }
    
    tags=merge(local.tags,{
            Name = "${var.project}-${var.environment}-${var.component}"
    }) 
}

resource "aws_autoscaling_group" "common" {
  name                      = "${var.project}-${var.environment}-${var.component}"
  max_size                  = 5
  min_size                  = 1
  health_check_grace_period = 90
  target_group_arns         = [aws_lb_target_group.common.arn]
  health_check_type         = "ELB"
  desired_capacity          = 4
  vpc_zone_identifier       = split(",",data.aws_ssm_parameter.private_subnet_ids.value)

  launch_template {
    id      = aws_launch_template.template.id
    version = aws_launch_template.template.latest_version
  }
  dynamic "tag"{
    for_each = merge(local.tags,{
        Name = "${var.project}-${var.environment}-${var.component}"
    })
    content{
        key                 = tag.key
      propagate_at_launch =true
      value               = tag.value
    }
  }

  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 50
    }
    triggers = ["launch_template"]
  }

  timeouts {
    delete = "15m"
  }
  
}

resource "aws_autoscaling_policy" "bat" {
  name                   = "${var.project}-${var.environment}-${var.component}"
  autoscaling_group_name = aws_autoscaling_group.common.name
  policy_type            = "TargetTrackingScaling"
  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }

    target_value = 75
  }
}

resource "aws_lb_listener_rule" "host_based_weighted_routing" {
  listener_arn ="${var.component}"  == "frontend" ? data.aws_ssm_parameter.frontend_alb_arn.value : data.aws_ssm_parameter.alb_arn.value
  priority = var.priority
  
  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.common.arn
  }

  condition {
    host_header {
      values = "${var.component}" =="frontend" ? ["${var.component}.ramana.site"]:["${var.component}.backend-${var.environment}.ramana.site"]
    }
  }
}