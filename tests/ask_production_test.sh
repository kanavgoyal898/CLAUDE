#!/usr/bin/env bash
# Tests for hooks/ask-production.pl. Each case feeds the hook the JSON that Claude Code sends
# before a Bash tool call, then checks whether it asks: an "ask" decision on stdout and exit 0.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/ask-production.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({tool_name => $ARGV[0], tool_input => {command => $ARGV[1]}, cwd => $ARGV[2]})' "$@"
}

# expect ask|run name command: ask wants an ask decision, run wants no output.
expect() {
  local want=$1 name=$2 cmd=$3 got=0 out saw=run
  out=$(input Bash "$cmd" "$tmp" | ASK_PRODUCTION_POLICY=${policy:-} "$hook" 2>&1) || got=$?
  printf '%s' "$out" | grep -F '"permissionDecision":"ask"' > /dev/null && saw=ask
  if [ "$got" -eq 0 ] && [ "$saw" = "$want" ]; then echo "ok   $name"
  else echo "FAIL $name: want $want, got $saw (exit $got)"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi
}

# Commands that change a live system: deploys, cluster and infrastructure changes.
expect ask "kubectl apply asks"                   'kubectl apply -f deploy.yaml'
expect ask "kubectl with a context asks"          'kubectl --context prod delete pod web-1'
expect ask "kubectl rollout restart asks"         'kubectl rollout restart deploy/web'
expect ask "kubectl scale asks"                   'kubectl scale deploy/web --replicas=0'
expect ask "helm upgrade asks"                    'helm upgrade --install web ./chart'
expect ask "helm uninstall asks"                  'helm uninstall web'
expect ask "terraform apply asks"                 'terraform apply -auto-approve'
expect ask "terraform -chdir destroy asks"        'terraform -chdir=infra destroy'
expect ask "terraform state rm asks"              'terraform state rm aws_instance.web'
expect ask "tofu apply asks"                      'tofu apply'
expect ask "pulumi up asks"                       'pulumi up --yes'
expect ask "cdk deploy asks"                      'npx cdk deploy --all'
expect ask "serverless deploy asks"               'serverless deploy --stage prod'
expect ask "vercel --prod asks"                   'vercel --prod'
expect ask "vercel deploy --prod asks"            'npx vercel deploy --prod'
expect ask "netlify deploy --prod asks"           'netlify deploy --prod --dir dist'
expect ask "fly deploy asks"                      'fly deploy'
expect ask "flyctl deploy asks"                   'flyctl deploy --app web'
expect ask "wrangler deploy asks"                 'npx wrangler deploy'
expect ask "firebase deploy asks"                 'firebase deploy --only hosting'
expect ask "gcloud run deploy asks"               'gcloud run deploy web --image x'
expect ask "gcloud app deploy asks"               'gcloud app deploy'
expect ask "aws cloudformation deploy asks"       'aws cloudformation deploy --template-file t.yml --stack-name web'
expect ask "aws ecs update-service asks"          'aws ecs update-service --cluster c --service web --force-new-deployment'
expect ask "aws lambda update asks"               'aws lambda update-function-code --function-name f --zip-file fileb://f.zip'
expect ask "aws s3 sync --delete asks"            'aws s3 sync dist s3://site --delete'
expect ask "aws s3 rm asks"                       'aws s3 rm s3://site/index.html'
expect ask "a git push to heroku asks"            'git push heroku main'
expect ask "eb deploy asks"                       'eb deploy web-prod'
expect ask "ansible-playbook asks"                'ansible-playbook -i prod site.yml'
expect ask "npm run deploy asks"                  'npm run deploy'
expect ask "pnpm deploy:prod asks"                'pnpm run deploy:prod'
expect ask "make deploy asks"                     'make deploy'
expect ask "a deploy workflow run asks"           'gh workflow run deploy.yml -f env=prod'
expect ask "sudo kubectl apply asks"              'sudo -E kubectl apply -f x.yaml'

# Forms found in review.
expect ask "aws s3 sync to a bucket asks"         'aws s3 sync dist s3://prod-site'
expect ask "aws s3 cp --recursive to a bucket asks" 'aws s3 cp dist s3://site --recursive'
expect ask "aws cloudformation create-stack asks" 'aws cloudformation create-stack --stack-name web --template-body file://t.yml'
expect ask "aws lambda delete-function asks"      'aws lambda delete-function --function-name f'
expect ask "aws dynamodb delete-table asks"       'aws dynamodb delete-table --table-name t'
expect ask "aws ec2 stop-instances asks"          'aws ec2 stop-instances --instance-ids i-1'
expect ask "wrangler pages deploy asks"           'npx wrangler pages deploy dist --branch main'
expect ask "wrangler versions deploy asks"        'wrangler versions deploy'
expect ask "a workflow run with -R first asks"    'gh workflow run -R org/app deploy.yml'
expect ask "a workflow run with --ref first asks" 'gh workflow run --ref main release.yml'
expect ask "a workflow run for production asks"   'gh workflow run ci.yml -f environment=production'
expect ask "kubectl --dry-run=none asks"          'kubectl apply --dry-run=none -f prod.yaml'
expect ask "terraform -chdir with a space asks"   'terraform -chdir infra apply -auto-approve'
expect ask "terraform refresh asks"               'terraform refresh'
expect ask "terraform workspace delete asks"      'terraform workspace delete staging'
expect ask "gcloud update-traffic asks"           'gcloud run services update-traffic web --to-latest'
expect ask "firebase -P prod deploy asks"         'firebase -P prod deploy'
expect ask "fly with a flag first asks"           'fly -a web deploy'
expect ask "a push to heroku-prod asks"           'git push heroku-prod main'
expect ask "kubectl exec asks"                    'kubectl exec web-1 -- rm -rf /data'
expect ask "kubectl -n prod cp asks"              'kubectl -n prod cp db.sql web-1:/tmp'
expect ask "docker stack deploy asks"             'docker stack deploy -c stack.yml web'
expect ask "argocd app sync asks"                 'argocd app sync web'
expect ask "helmfile apply asks"                  'helmfile apply'
expect ask "helmfile -e prod sync asks"           'helmfile -e prod sync'

# Forms found in the security review.
expect ask "aws-vault exec -- terraform asks"     'aws-vault exec prod -- terraform apply'
expect ask "aws-vault exec -- aws s3 rm asks"     'aws-vault exec prod -- aws s3 rm s3://b --recursive'
expect ask "op run -- terraform asks"             'op run -- terraform apply'
expect ask "doppler run -- npm deploy asks"       'doppler run -- npm run deploy'
expect ask "infisical run -- kubectl asks"        'infisical run -- kubectl apply -f x'
expect ask "dotenv -e -- npm deploy asks"         'dotenv -e .env.prod -- npm run deploy'
expect ask "direnv exec terraform asks"           'direnv exec . terraform apply'
expect ask "uv run ansible-playbook asks"         'uv run ansible-playbook site.yml'
expect ask "poetry run ansible-playbook asks"     'poetry run ansible-playbook site.yml'
expect ask "npx -y wrangler@latest deploy asks"   'npx -y wrangler@latest deploy'
expect ask "./deploy.sh asks"                     './deploy.sh'
expect ask "bash scripts/deploy.sh asks"          'bash scripts/deploy.sh prod'
expect ask "sh -e deploy.sh asks"                 'sh -e deploy.sh'
expect ask "pnpm --filter deploy asks"            'pnpm --filter web deploy'
expect ask "npm --prefix run deploy asks"         'npm --prefix web run deploy'
expect ask "npm run-script deploy asks"           'npm run-script deploy'
expect ask "yarn workspace deploy asks"           'yarn workspace web deploy'
expect ask "turbo run deploy asks"                'turbo run deploy'
expect ask "terragrunt apply asks"                'terragrunt run-all apply'
expect ask "sam deploy asks"                      'sam deploy --guided'
expect ask "az webapp deploy asks"                'az webapp deploy --name web --src-path app.zip'
expect ask "az group delete asks"                 'az group delete --name rg-prod'

# Forms found in the last review.
expect ask "aws-vault --duration before the profile asks" 'aws-vault exec --duration 1h prod terraform apply'
expect ask "xargs kubectl exec -- asks"           'ls | xargs -I{} kubectl exec {} -- rm -rf /data'
expect ask "op run kubectl exec -- asks"          'op run kubectl exec web -- sh'
expect ask "kubectl exec of --help still asks"    'kubectl exec web -- app --help'
expect ask "a --dry-run inside the pod still asks" 'kubectl exec web -- tool --dry-run'
expect ask "a script given -n still asks"         'bash deploy.sh -n prod'
expect ask "aws ssm send-command asks"            'aws ssm send-command --document-name AWS-RunShellScript --targets Key=x,Values=y'
expect ask "aws ec2 start-instances asks"         'aws ec2 start-instances --instance-ids i-1'
expect ask "aws iam attach-role-policy asks"      'aws iam attach-role-policy --role-name r --policy-arn a'
expect ask "aws lambda invoke asks"               'aws lambda invoke --function-name f out.json'
expect ask "aws s3 mv from a bucket asks"         'aws s3 mv s3://prod/data ./data --recursive'
expect ask "aws s3 cp from stdin asks"            'aws s3 cp - s3://prod/key'
expect ask "gcloud instances stop asks"           'gcloud compute instances stop prod-db'
expect ask "gcloud instances create asks"         'gcloud compute instances create web'
expect ask "gcloud delete with --format list asks" 'gcloud run services delete web --format list'
expect ask "docker --context stack deploy asks"   'docker --context prod stack deploy -c s.yml web'
expect ask "heroku run asks"                      'heroku run rails db:migrate -a web'
expect ask "heroku restart asks"                  'heroku restart -a web'

# Reads, plans and dry runs do not ask, or the prompts stop being read.
expect run "kubectl get runs"                     'kubectl get pods -l app=delete'
expect run "kubectl describe runs"                'kubectl describe deploy/web'
expect run "kubectl logs runs"                    'kubectl logs web-1'
expect run "kubectl apply --dry-run runs"         'kubectl apply --dry-run=client -f x.yaml'
expect run "kubectl diff runs"                    'kubectl diff -f x.yaml'
expect run "helm template runs"                   'helm template web ./chart'
expect run "helm upgrade --dry-run runs"          'helm upgrade web ./chart --dry-run'
expect run "terraform plan runs"                  'terraform plan -out plan.bin'
expect run "terraform init runs"                  'terraform init'
expect run "pulumi preview runs"                  'pulumi preview'
expect run "cdk diff runs"                        'npx cdk diff'
expect run "vercel preview deploy runs"           'vercel deploy'
expect run "netlify draft deploy runs"            'netlify deploy --dir dist'
expect run "aws s3 ls runs"                       'aws s3 ls s3://site'
expect run "aws s3 sync without --delete runs"    'aws s3 sync s3://site ./backup'
expect run "aws describe runs"                    'aws ecs describe-services --cluster c'
expect run "ansible-playbook --check runs"        'ansible-playbook -i prod site.yml --check'
expect run "a git push to origin runs"            'git push origin feat/x'
expect run "npm run build runs"                   'npm run build'
expect run "a commit about deploys runs"          'git commit -m "kubectl apply was wrong"'
expect run "grep for deploy runs"                 "grep -rn 'terraform apply' docs"
expect run "aws s3 cp from a bucket runs"         'aws s3 cp s3://site/index.html ./index.html'
expect run "aws s3 sync from a bucket runs"       'aws s3 sync s3://site ./backup'
expect run "gcloud components update runs"        'gcloud components update'
expect run "kubectl logs with a create container runs" 'kubectl logs web -c create'
expect run "kubectl rollout status runs"          'kubectl rollout status deploy/web'
expect run "helmfile diff runs"                   'helmfile diff'
expect run "terraform -chdir plan runs"           'terraform -chdir infra plan'
expect run "ansible --syntax-check runs"          'ansible-playbook --syntax-check site.yml'
expect run "ansible --list-hosts runs"            'ansible-playbook --list-hosts site.yml'
expect run "make -n deploy runs"                  'make -n deploy'
expect run "wrangler deploy --dry-run runs"       'wrangler deploy --dry-run'
expect run "vercel build --prod runs"             'vercel build --prod'
expect run "gcloud deploy releases list runs"     'gcloud deploy releases list'
expect run "terraform apply -help runs"           'terraform apply -help'
expect run "firebase deploy --help runs"          'firebase deploy --help'
expect run "kubectl cp from a pod runs"           'kubectl cp web:/var/log/app.log ./app.log'
expect run "a workflow on a prod-named branch runs" 'gh workflow run ci.yml --ref feat/prod-fix'
expect run "a workflow with a product input runs" 'gh workflow run lint.yml -f product=web'
expect run "aws describe with a create- name runs" 'aws cloudformation describe-stacks --stack-name create-users'
expect run "aws get-parameter with an update- name runs" 'aws ssm get-parameter --name update-flag'
expect run "cat deploy.sh runs"                   'cat deploy.sh'
expect run "shellcheck deploy.sh runs"            'shellcheck scripts/deploy.sh'
expect run "bash -n deploy.sh runs"               'bash -n deploy.sh'
expect run "uv run pytest runs"                   'uv run pytest'
expect run "a ci workflow run runs"               'gh workflow run ci.yml'

got=0; out=$(printf 'not json' | "$hook" 2>&1) || got=$?
if [ "$got" -eq 0 ] && [ -z "$out" ]; then echo "ok   input that is not JSON runs quietly"
else echo "FAIL input that is not JSON: exit $got, output '$out'"; failures=$((failures + 1)); fi

out=$(input Bash 'terraform destroy' "$tmp" | "$hook")
if printf '%s' "$out" | grep -F 'ask-production:' > /dev/null; then echo "ok   the reason names the hook"
else echo "FAIL the reason lacks the hook name: $out"; failures=$((failures + 1)); fi

policy="$tmp/missing"
expect ask "a missing policy file asks"           'ls'
printf '^make\\s+ship(?:\\s|$)  # ships it\n' > "$tmp/mine"; policy="$tmp/mine"
expect ask "a custom policy rule asks"            'make ship'
expect run "a custom policy drops the defaults"   'terraform apply'
unset policy

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
