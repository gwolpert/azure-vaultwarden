#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

grep -q "param vaultwardenImageTag string = '1.38.0'" bicep/main.bicep
grep -q 'param enforceSingleOrgWithResetPwPolicy bool = false' bicep/main.bicep
grep -q 'enforceSingleOrgWithResetPwPolicy: enforceSingleOrgWithResetPwPolicy' bicep/main.bicep
grep -q 'param enforceSingleOrgWithResetPwPolicy bool' bicep/modules/app-service.bicep
grep -q 'ENFORCE_SINGLE_ORG_WITH_RESET_PW_POLICY: string(enforceSingleOrgWithResetPwPolicy)' bicep/modules/app-service.bicep

echo 'Vaultwarden 1.38.0 upgrade configuration validated'
