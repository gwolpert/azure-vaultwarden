---
layout: default
title: Backup and Recovery
---

# Backup and Recovery

This document explains the backup and recovery strategy for Vaultwarden data stored in Azure Database for PostgreSQL Flexible Server and Azure Files.

## Overview

Azure Database for PostgreSQL Flexible Server provides **built-in automated backups** with no additional configuration required. Backups are automatically enabled when the PostgreSQL server is provisioned.

### Backup Features

- **Continuous automated backups**: Full snapshots plus transaction-log archival
- **Point-in-time restore (PITR)**: Restore to any second within the retention period
- **35-day retention**: Default backup retention period (the maximum offered by the service)
- **Geo-redundant backup**: Enabled by default — backups are replicated to the Azure paired region for cross-region disaster recovery
- **No manual setup required**: Backups are managed entirely by Azure

## Backup Configuration

The PostgreSQL Flexible Server is deployed with the following backup settings:

| Setting | Value |
|---------|-------|
| **Backup retention** | 35 days |
| **Backup type** | Automated snapshots + continuous transaction-log archival |
| **Point-in-time restore** | Supported (any second within the retention period) |
| **Geo-redundancy** | Enabled (replicated to the Azure paired region) |

> **Note:** Geo-redundant backup is set at server creation time and cannot be toggled on an existing PostgreSQL Flexible Server — changing it requires recreating the server (and migrating data).

## Recovery Procedures

### Point-in-Time Restore

Restore the database to any point within the retention period:

```bash
# Restore to a specific point in time
az postgres flexible-server restore \
  --resource-group vaultwarden-dev-rg \
  --name vaultwarden-dev-psql-restored \
  --source-server vaultwarden-dev-psql \
  --restore-time "2024-01-15T10:30:00Z"
```

**Note**: This creates a new server with the restored data. You will need to update the `DATABASE_URL` secret in Key Vault to point to the new server.

### Manual Backup with pg_dump

For additional backup control, use `pg_dump`:

```bash
# Set variables
RESOURCE_GROUP="vaultwarden-dev-rg"
SERVER_NAME="vaultwarden-dev-psql"
DB_NAME="vaultwarden"
ADMIN_USER="vaultwardenadmin"

# Get the server FQDN
FQDN=$(az postgres flexible-server show \
  --resource-group "$RESOURCE_GROUP" \
  --name "$SERVER_NAME" \
  --query "fullyQualifiedDomainName" -o tsv)

# Set password via environment variable (avoid passing in connection string)
export PGPASSWORD="<your-admin-password>"

# Create a backup (requires network access to the server)
pg_dump "postgresql://${ADMIN_USER}@${FQDN}:5432/${DB_NAME}?sslmode=require" \
  --file vaultwarden-backup.sql

unset PGPASSWORD
```

**Note**: Since the PostgreSQL server is VNet-integrated (private access only), `pg_dump` must be run from a machine with network access to the VNet (e.g., an Azure VM in the same VNet, or via VPN/ExpressRoute).

### Restore from pg_dump

```bash
export PGPASSWORD="<your-admin-password>"

# Restore from a backup file
psql "postgresql://${ADMIN_USER}@${FQDN}:5432/${DB_NAME}?sslmode=require" \
  --file vaultwarden-backup.sql

unset PGPASSWORD
```

### Azure Files Snapshot and Restore Rehearsal

The mounted file share contains attachments, Sends, the favicon cache, and the JWT signing keypair. Before an upgrade, stop the staging App Service to quiesce writes, record the UTC time, and create a share snapshot:

```bash
RESOURCE_GROUP="vaultwarden-staging-rg"
APP_NAME="vaultwarden-staging-app"
STORAGE_ACCOUNT="<staging-storage-account>"
FILE_SHARE="<staging-file-share>"

az webapp stop --resource-group "$RESOURCE_GROUP" --name "$APP_NAME"

SNAPSHOT=$(az storage share snapshot \
  --account-name "$STORAGE_ACCOUNT" \
  --name "$FILE_SHARE" \
  --query snapshot -o tsv)

printf 'Azure Files snapshot: %s\n' "$SNAPSHOT"
```

From a machine with access to the storage account's private endpoint, use the Azure portal or mount the snapshot and copy its complete contents into a separate temporary restore directory or test share. Verify that representative attachments and both `rsa_key.pem` and `rsa_key.pub.pem` can be read from the restored copy. Do not overwrite the source share during a rehearsal.

A share snapshot remains in the same storage account. If the rollback plan must also protect against storage-account deletion, copy the snapshot contents to a separately protected storage account or configure Azure Files vaulted backup before the upgrade.

Start the staging App Service only after the PostgreSQL and Azure Files recovery points have both been recorded:

```bash
az webapp start --resource-group "$RESOURCE_GROUP" --name "$APP_NAME"
```

Record the PostgreSQL restore point or dump, the Azure Files snapshot identifier, the restore-test result, and the interval between those recovery points and the upgrade. That interval plus any writes accepted after the upgrade is the expected data-loss window for a full rollback.

### Migration-Sensitive Rollback

Changing the image tag back does not reverse PostgreSQL migrations or account changes. If the upgraded data is incompatible with the previous image:

1. Stop the App Service to prevent additional writes.
2. Restore PostgreSQL and Azure Files from the matched pre-upgrade recovery points.
3. Redeploy the retained pre-upgrade parameters with the previous image tag.
4. Verify Key Vault references, the Azure Files mount, login and sync, attachments, and admin access before reopening the service.

## Verifying Backups

### Check Backup Status

```bash
az postgres flexible-server show \
  --resource-group vaultwarden-dev-rg \
  --name vaultwarden-dev-psql \
  --query "{backupRetentionDays:backup.backupRetentionDays, geoRedundantBackup:backup.geoRedundantBackup, earliestRestoreDate:backup.earliestRestoreDate}"
```

## Data Protection

In addition to automated backups, the deployment includes:

- **Geo-redundant storage (GRS)** for the Azure Files data share — attachments and Send files are replicated to the Azure paired region, providing disaster-recovery protection
- **Optional CanNotDelete resource lock** on the PostgreSQL server to prevent accidental deletion (enable by setting `enablePostgresqlLock=true`; requires `Microsoft.Authorization/locks/write` permission on the deploying principal)
- **VNet integration** ensures the database is only accessible within the private network
- **SSL enforcement** for all database connections
- **Encryption at rest** managed by Azure

## Troubleshooting

### Cannot Restore to a Specific Point in Time

**Cause**: The requested restore time is outside the backup retention window.

**Solution**: Check the earliest available restore point:
```bash
az postgres flexible-server show \
  --resource-group vaultwarden-dev-rg \
  --name vaultwarden-dev-psql \
  --query "backup.earliestRestoreDate"
```

### Restore Creates a New Server

**Expected behavior**: Point-in-time restore always creates a new server. After verifying the restored data:
1. Update the `DATABASE_URL` secret in Key Vault with the new server's connection string
2. Restart the App Service to pick up the new connection
3. Delete the old server when no longer needed

## See Also

- [Azure Database for PostgreSQL - Backup and Restore](https://learn.microsoft.com/azure/postgresql/flexible-server/concepts-backup-restore)
- [Point-in-Time Restore](https://learn.microsoft.com/azure/postgresql/flexible-server/how-to-restore-server-portal)
- [Architecture Overview]({% link ARCHITECTURE.md %})
