// ========================================
// App Service Module
// ========================================

targetScope = 'resourceGroup'

@description('The base name for resources (without suffixes)')
param baseName string

@description('The Azure region where resources will be deployed')
param location string

@description('Resource ID of the App Service Plan')
param appServicePlanResourceId string

@description('Resource ID of the subnet for VNet integration')
param subnetResourceId string

@description('Resource ID of the Log Analytics Workspace')
param logAnalyticsWorkspaceResourceId string

@description('The domain name for Vaultwarden')
param domainName string

@description('Allow new user signups')
param signupsAllowed bool

@description('Vaultwarden container image tag')
param vaultwardenImageTag string

@description('Require an account-recovery-enabled organization to be the user\'s only organization')
param enforceSingleOrgWithResetPwPolicy bool

@description('Admin token configuration (URI to Key Vault secret)')
param adminTokenSecretUri string = ''

@description('Database URL configuration (URI to Key Vault secret)')
param databaseUrlSecretUri string

@description('Name of the Storage Account hosting the Vaultwarden data file share. The account must live in the same resource group as this App Service.')
param storageAccountName string

@description('Name of the file share inside the storage account that holds persistent Vaultwarden data (attachments, sends, favicon cache, and the JWT RSA signing keypair).')
param dataFileShareName string

@description('Path inside the container where the data share is mounted. Vaultwarden stores attachments, sends, the favicon cache, and the JWT RSA keypair as subdirectories/files under this path. TEMPLATES_FOLDER is intentionally left on the local container disk because upstream Vaultwarden requires it to be a local path.')
@minLength(2)
param dataMountPath string = '/data'

@description('Per-user total attachment storage limit in kilobytes. The default of 1024000 KB (1000 MiB) caps each user\'s cumulative attachment storage.')
@minValue(1)
param userAttachmentLimitKB int = 1024000

@description('Per-organization total attachment storage limit in kilobytes. The default of 262144000 KB (250 GiB) caps the total attachment storage for an entire organization.')
@minValue(1)
param orgAttachmentLimitKB int = 262144000

@description('Per-user total Send storage limit in kilobytes. The default of 102400 KB (100 MiB) caps each user\'s cumulative Send file storage. Sends are ephemeral (auto-expire), so a fraction of the attachment budget is sufficient.')
@minValue(1)
param userSendLimitKB int = 102400

@description('IPv4 addresses or CIDR ranges allowed to reach the App Service SCM (Kudu) admin surface. Empty = no IP restriction. See README for the /admin web-route limitation.')
param adminAllowedIpAddresses array = []

@description('Resource tags applied to the App Service.')
param tags object = {}

// Build SCM IP restriction rules from the admin allow-list. When the list is empty
// we leave SCM rules unset so the platform default (Allow) remains.
var scmIpSecurityRestrictions = [for (ip, i) in adminAllowedIpAddresses: {
  ipAddress: ip
  action: 'Allow'
  priority: 100 + i
  name: 'AllowAdminIp${i}'
  description: 'Allow access to Kudu/SCM admin surface'
}]
var hasAdminIpAllowList = !empty(adminAllowedIpAddresses)

// Build the full App Service name using naming convention
// Official abbreviation: 'app'
var appServiceName = '${baseName}-app'

// Reference the existing storage account so we can read its primary access key
// for the Azure Files SMB mount. The Web Apps `azurestorageaccounts` siteConfig
// requires the raw access key — Key Vault references are not supported there.
resource storageAccount 'Microsoft.Storage/storageAccounts@2026-04-01' existing = {
  name: storageAccountName
}

// Deploy App Service (Web App for Containers)
module appServiceDeployment 'br/public:avm/res/web/site:0.24.1' = {
  name: '${deployment().name}-avm'
  params: {
    name: appServiceName
    location: location
    tags: tags
    kind: 'app,linux,container'
    serverFarmResourceId: appServicePlanResourceId
    managedIdentities: {
      systemAssigned: true
    }
    virtualNetworkSubnetResourceId: subnetResourceId
    siteConfig: {
      linuxFxVersion: 'DOCKER|vaultwarden/server:${vaultwardenImageTag}'
      alwaysOn: true
      // Route all outbound traffic through the VNet integration. Required so
      // Key Vault reference resolution (ADMIN_TOKEN, DATABASE_URL) exits via
      // the App Service subnet and matches the Microsoft.KeyVault service
      // endpoint rule on the Key Vault firewall. Without this, Key Vault
      // references fail at runtime with "site was denied access to Key
      // Vault reference's vault".
      vnetRouteAllEnabled: true
      scmIpSecurityRestrictionsUseMain: false
      scmIpSecurityRestrictionsDefaultAction: hasAdminIpAllowList ? 'Deny' : 'Allow'
      scmIpSecurityRestrictions: hasAdminIpAllowList ? scmIpSecurityRestrictions : null
    }
    httpsOnly: true
    // Mount the data Azure Files share into the container so Vaultwarden
    // writes ATTACHMENTS_FOLDER, SENDS_FOLDER, ICON_CACHE_FOLDER, and
    // RSA_KEY_FILENAME to durable, VNet-restricted storage instead of the
    // ephemeral container disk. The Web Apps
    // `azurestorageaccounts` config does not accept Key Vault references,
    // so the access key is read directly from the storage account using
    // listKeys() at deploy time.
    configs: [
      {
        // Manage the Vaultwarden app settings via the dedicated `appsettings`
        // sub-resource with `retainCurrentAppSettings: true` so that any
        // environment variables added out-of-band (Azure Portal, CLI, ARM,
        // future Bicep deployments) are preserved. Values declared here
        // override matching keys; everything else is left untouched.
        name: 'appsettings'
        retainCurrentAppSettings: true
        // The secure AVM dictionary contains ordinary settings and Key Vault references, not secret values.
#disable-next-line use-secure-value-for-secure-inputs
        properties: union({
          DOMAIN: domainName != '' ? domainName : 'https://${appServiceName}.azurewebsites.net'
          SIGNUPS_ALLOWED: string(signupsAllowed)
          ENFORCE_SINGLE_ORG_WITH_RESET_PW_POLICY: string(enforceSingleOrgWithResetPwPolicy)
          DATABASE_URL: '@Microsoft.KeyVault(SecretUri=${databaseUrlSecretUri})'
          IP_HEADER: 'X-Client-IP'
          WEBSITES_ENABLE_APP_SERVICE_STORAGE: 'false'
          // Persist Vaultwarden attachments, sends, the favicon cache, and the
          // generated JWT RSA keypair on the Azure Files share mounted at
          // dataMountPath instead of the ephemeral container disk. Offloading
          // the icon cache avoids re-downloading favicons after every container
          // restart, and persisting the RSA key keeps existing client sessions
          // valid across restarts/redeploys (Vaultwarden auto-generates a new
          // keypair when the file is missing, which would otherwise invalidate
          // every issued JWT). TEMPLATES_FOLDER is intentionally NOT moved
          // here: upstream Vaultwarden requires it to be a local path.
          ATTACHMENTS_FOLDER: '${dataMountPath}/attachments'
          SENDS_FOLDER: '${dataMountPath}/sends'
          ICON_CACHE_FOLDER: '${dataMountPath}/icon_cache'
          // RSA_KEY_FILENAME is a path *prefix*; Vaultwarden appends `.pem`
          // and `.pub.pem` to produce the private and public key files.
          RSA_KEY_FILENAME: '${dataMountPath}/rsa_key'
          // Cap the total cumulative attachment storage per user (default
          // 1000 MiB ≈ 1 GB) and per organization (default 250 GiB). These
          // are quotas on *all* attachments a user/org has, not on a single
          // file.
          USER_ATTACHMENT_LIMIT: string(userAttachmentLimitKB)
          ORG_ATTACHMENT_LIMIT: string(orgAttachmentLimitKB)
          // Cap per-user Send file storage (default 100 MiB). Sends are
          // ephemeral and auto-expire, so a smaller budget than attachments
          // is appropriate.
          USER_SEND_LIMIT: string(userSendLimitKB)
        }, adminTokenSecretUri != '' ? {
          ADMIN_TOKEN: '@Microsoft.KeyVault(SecretUri=${adminTokenSecretUri})'
        } : {})
      }
      {
        name: 'azurestorageaccounts'
        properties: {
          '${dataFileShareName}': {
            type: 'AzureFiles'
            accountName: storageAccountName
            shareName: dataFileShareName
            mountPath: dataMountPath
            protocol: 'Smb'
            // Select the access key by name so we don't depend on array order.
            accessKey: filter(storageAccount.listKeys().keys, k => k.keyName == 'key1')[0].value
          }
        }
      }
    ]
    diagnosticSettings: [
      {
        workspaceResourceId: logAnalyticsWorkspaceResourceId
        logAnalyticsDestinationType: 'Dedicated'
        logCategoriesAndGroups: [
          {
            categoryGroup: 'allLogs'
          }
        ]
        metricCategories: [
          {
            category: 'AllMetrics'
          }
        ]
      }
    ]
  }
}

output name string = appServiceDeployment.outputs.name
output resourceId string = appServiceDeployment.outputs.resourceId
output defaultHostname string = appServiceDeployment.outputs.defaultHostname
output systemAssignedMIPrincipalId string = appServiceDeployment.outputs.systemAssignedMIPrincipalId!
