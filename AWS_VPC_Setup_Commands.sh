#!/bin/bash

################################################################################
#                     AWS VPC Infrastructure Setup Script                      #
#                      Complete Production VPC Deployment                      #
################################################################################

/**Configure AWS CLI with access credentials**/
aws configure

/**Verify AWS identity and get caller information**/
aws sts get-caller-identity


# ============================================================================ #
#                           EC2 INSTANCE MANAGEMENT                             #
# ============================================================================ #

/**Stop EC2 instances in different regions**/
aws ec2 stop-instances --instance-ids i-0e15664d8df20a804 --region ap-southeast-2
aws ec2 stop-instances --instance-ids i-019c08472c13511ad --region us-east-1

/**Start EC2 instance**/
aws ec2 start-instances --instance-ids i-03b4059f8116e7941


# ============================================================================ #
#                            S3 STORAGE SERVICES                                #
# ============================================================================ #

/**List all S3 buckets**/
aws s3 ls

/**Create a new S3 bucket**/
aws s3 mb s3://puneethbucket-3-jan-2026


# ============================================================================ #
#                     IDENTITY & ACCESS MANAGEMENT (IAM)                        #
# ============================================================================ #

/**Create IAM user**/
aws iam create-user --user-name user2_aws

/**List all IAM users**/
aws iam list-users

/**List all IAM roles**/
aws iam list-roles


# ============================================================================ #
#                              VPC CONFIGURATION                                #
# ============================================================================ #

/**Create VPC with CIDR block 192.168.0.0/16**/
aws ec2 create-vpc --cidr-block 192.168.0.0/16 --tag-specifications 'ResourceType=vpc,Tags=[{Key=Name,Value=prod-vpc-192}]'

/**Store VPC ID in variable**/
VPC_ID=vpc-0134abf6d31e1130c
echo $VPC_ID

/**Enable DNS support for VPC**/
aws ec2 modify-vpc-attribute --vpc-id $VPC_ID --enable-dns-support

/**Enable DNS hostnames for VPC**/
aws ec2 modify-vpc-attribute --vpc-id $VPC_ID --enable-dns-hostnames


# ============================================================================ #
#                            SUBNET CONFIGURATION                               #
# ============================================================================ #

/**Create public subnet in VPC (CIDR: 192.168.1.0/24, AZ: us-east-1a)**/
aws ec2 create-subnet --vpc-id $VPC_ID --cidr-block 192.168.1.0/24 --availability-zone us-east-1a --tag-specifications 'ResourceType=subnet,Tags=[{Key=Name,Value=public-subnet-192}]'

/**Store public subnet ID**/
PUBLIC_SUBNET_ID=subnet-00f4fdbc526d0ffe6

/**Create private subnet in VPC (CIDR: 192.168.2.0/24, AZ: us-east-1a)**/
aws ec2 create-subnet --vpc-id $VPC_ID --cidr-block 192.168.2.0/24 --availability-zone us-east-1a --tag-specifications 'ResourceType=subnet,Tags=[{Key=Name,Value=private-subnet-192}]'

/**Store private subnet ID**/
PRIVATE_SUBNET_ID=subnet-0675d56f7083cc9dd


# ============================================================================ #
#                      INTERNET GATEWAY & ROUTING                               #
# ============================================================================ #

/**Create Internet Gateway for VPC**/
aws ec2 create-internet-gateway --tag-specifications 'ResourceType=internet-gateway,Tags=[{Key=Name,Value=igw-192}]'

/**Store Internet Gateway ID**/
IGW_ID=igw-0bfeab30a6f5744cd

/**Attach Internet Gateway to VPC**/
aws ec2 attach-internet-gateway --internet-gateway-id $IGW_ID --vpc-id $VPC_ID

/**Create route table for public subnet**/
aws ec2 create-route-table --vpc-id $VPC_ID --tag-specifications 'ResourceType=route-table,Tags=[{Key=Name,Value=public-rt-192}]'

/**Store route table ID**/
RTB_ID=rtb-02a20c9484676c741

/**Create default route to Internet Gateway (0.0.0.0/0)**/
aws ec2 create-route --route-table-id $RTB_ID --destination-cidr-block 0.0.0.0/0 --gateway-id $IGW_ID

/**Associate route table with public subnet**/
aws ec2 associate-route-table --subnet-id $PUBLIC_SUBNET_ID --route-table-id $RTB_ID

/**Enable auto-assign public IP for public subnet**/
aws ec2 modify-subnet-attribute --subnet-id $PUBLIC_SUBNET_ID --map-public-ip-on-launch


# ============================================================================ #
#                    VPC FLOW LOGS & MONITORING SETUP                           #
# ============================================================================ #

/**Create S3 bucket for VPC Flow Logs with timestamp**/
FLOWLOG_BUCKET="puneeth-vpc-flowlogs-$(date +%s)"
aws s3api create-bucket --bucket $FLOWLOG_BUCKET --region us-east-1
aws s3 ls | grep $FLOWLOG_BUCKET

/**Create IAM role trust policy file for VPC Flow Logs**/
cat > flowlogs-trust.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Service": "vpc-flow-logs.amazonaws.com"
      },
      "Action": "sts:AssumeRole"
    }
  ]
}
EOF

/**Create IAM role for VPC Flow Logs**/
aws iam create-role --role-name VPCFlowLogsRole --assume-role-policy-document file://flowlogs-trust.json

/**Create IAM policy file for VPC Flow Logs to write to S3**/
cat > flowlogs-policy.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "s3:PutObject",
        "s3:GetBucketAcl"
      ],
      "Resource": [
        "arn:aws:s3:::$FLOWLOG_BUCKET",
        "arn:aws:s3:::$FLOWLOG_BUCKET/*"
      ]
    }
  ]
}
EOF

/**Attach inline policy to IAM role**/
aws iam put-role-policy --role-name VPCFlowLogsRole --policy-name VPCFlowLogsToS3 --policy-document file://flowlogs-policy.json

/**Enable VPC Flow Logs to S3 bucket**/
FLOWLOG_ID=$(aws ec2 create-flow-logs \
  --resource-type VPC \
  --resource-ids $VPC_ID \
  --traffic-type ALL \
  --log-destination-type s3 \
  --log-destination arn:aws:s3:::$FLOWLOG_BUCKET \
  --query 'FlowLogIds[0]' \
  --output text)
echo "FLOWLOG_ID=$FLOWLOG_ID"


# ============================================================================ #
#                         SECURITY GROUP CONFIGURATION                          #
# ============================================================================ #

/**Create Security Group for web server (Allow HTTP and SSH)**/
SG_ID=$(aws ec2 create-security-group \
  --group-name web-sg \
  --description "Allow HTTP and SSH" \
  --vpc-id $VPC_ID \
  --query 'GroupId' \
  --output text)
echo "SG_ID=$SG_ID"

/**Add inbound rule for SSH (Port 22)**/
aws ec2 authorize-security-group-ingress --group-id $SG_ID --protocol tcp --port 22 --cidr 0.0.0.0/0

/**Add inbound rule for HTTP (Port 80)**/
aws ec2 authorize-security-group-ingress --group-id $SG_ID --protocol tcp --port 80 --cidr 0.0.0.0/0


# ============================================================================ #
#                          EC2 KEY PAIR MANAGEMENT                              #
# ============================================================================ #

/**Create EC2 key pair and save private key to file**/
aws ec2 create-key-pair --key-name web-key --query 'KeyMaterial' --output text > web-key.pem

/**Set appropriate permissions on private key file**/
chmod 400 web-key.pem


# ============================================================================ #
#                        EC2 INSTANCE DEPLOYMENT                                #
# ============================================================================ #

/**Create user data script to install and configure Apache web server**/
cat > userdata.sh <<EOF
#!/bin/bash
yum update -y
yum install httpd -y
systemctl start httpd
systemctl enable httpd

echo "<h1>Hello from EC2</h1>" > /var/www/html/index.html
echo "<p>Instance ID: \$(curl -s http://169.254.169.254/latest/meta-data/instance-id)</p>" >> /var/www/html/index.html
echo "<p>AZ: \$(curl -s http://169.254.169.254/latest/meta-data/placement/availability-zone)</p>" >> /var/www/html/index.html
EOF

/**Get latest Amazon Linux 2 AMI ID**/
AMI_ID=$(aws ec2 describe-images \
  --owners amazon \
  --filters "Name=name,Values=amzn2-ami-hvm-*-x86_64-gp2" \
  --query 'Images | sort_by(@, &CreationDate)[-1].ImageId' \
  --output text)
echo "AMI_ID=$AMI_ID"

/**List all subnets in VPC**/
aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" --query 'Subnets[*].[SubnetId,CidrBlock]' --output table

/**Launch EC2 instance in public subnet with Apache web server**/
INSTANCE_ID=$(aws ec2 run-instances \
  --image-id $AMI_ID \
  --instance-type t2.micro \
  --key-name web-key \
  --security-group-ids $SG_ID \
  --subnet-id $PUBLIC_SUBNET_ID \
  --associate-public-ip-address \
  --user-data file://userdata.sh \
  --query 'Instances[0].InstanceId' \
  --output text)
echo "INSTANCE_ID=$INSTANCE_ID"

/**Get public IP address of EC2 instance**/
PUBLIC_IP=$(aws ec2 describe-instances \
  --instance-ids $INSTANCE_ID \
  --query 'Reservations[0].Instances[0].PublicIpAddress' \
  --output text)
echo "Public IP: $PUBLIC_IP"


# ============================================================================ #
#                        TESTING & VERIFICATION                                 #
# ============================================================================ #

/**Test web server by accessing EC2 instance metadata service**/
curl http://169.254.169.254/latest/meta-data/instance-id


################################################################################
#                              END OF SCRIPT                                   #
################################################################################
