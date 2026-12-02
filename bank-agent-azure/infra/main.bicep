// Provisions the Azure resources for bank-agent-azure.
//
//   az group create -n rg-bank-agent-azure -l westeurope
//   az deployment group create -g rg-bank-agent-azure -f infra/main.bicep \
//       -p infra/main.parameters.json
//
// After deployment, register the Entra ID app (see infra/README.md) and store the
// secrets in Key Vault, then build and push the container image
// (see infra/README.md#deploy-the-app).
@description('Azure region for all resources')
param location string = resourceGroup().location

@description('Environment name prefix, e.g. dev or prod')
param environmentName string = 'dev'

@description('Entra ID tenant id (used for the resource-server issuer and app registration)')
param tenantId string

@description('Container image, e.g. ghcr.io/<org>/bank-agent-azure:latest')
param containerImage string

@description('Allowed CORS origin for the API, e.g. https://bank.example.com')
param allowedOrigin string = '*'

var unique = uniqueString(resourceGroup().id)
var naming = {
  logAnalytics: 'log-${environmentName}-${unique}'
  appInsights: 'appi-${environmentName}-${unique}'
  keyVault: 'kv-${environmentName}-${unique}'
  storage: 'st${environmentName}${unique}'
  foundry: 'foundry-${environmentName}-${unique}'
  search: 'srch-${environmentName}-${unique}'
  postgres: 'psql-${environmentName}-${unique}'
  redis: 'redis-${environmentName}-${unique}'
  serviceBus: 'sb-${environmentName}-${unique}'
  containerEnv: 'cae-${environmentName}-${unique}'
  identity: 'id-${environmentName}-${unique}'
  app: 'ca-bank-app-${environmentName}'
  mcp: 'ca-bank-mcp-${environmentName}'
}

// ---------------------------------------------------------------- monitoring
resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: naming.logAnalytics
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: naming.appInsights
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logAnalytics.id
  }
}

// ---------------------------------------------------------------- identity
resource managedIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: naming.identity
  location: location
}

// ---------------------------------------------------------------- key vault
resource keyVault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: naming.keyVault
  location: location
  properties: {
    tenantId: tenantId
    sku: { family: 'A', name: 'standard' }
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 90
    publicNetworkAccess: 'Enabled' // switch to 'Disabled' + private endpoint for prod
  }
}

resource kvSecretsUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(keyVault.id, managedIdentity.id, 'Key Vault Secrets User')
  scope: keyVault
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions',
      '4633458b-17de-408a-b874-0445c86b69e6') // Key Vault Secrets User
    principalId: managedIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// ---------------------------------------------------------------- storage
resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: naming.storage
  location: location
  sku: { name: 'Standard_LRS' }
  kind: 'StorageV2'
  properties: {
    allowBlobPublicAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storage
  name: 'default'
  resource container 'containers' = {
    name: 'bank-artifacts'
    properties: { publicAccess: 'None' }
  }
}

resource blobContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(storage.id, managedIdentity.id, 'Storage Blob Data Contributor')
  scope: storage
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions',
      'ba92f5b4-2d11-453d-a403-e96b0029c9fe') // Storage Blob Data Contributor
    principalId: managedIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// ---------------------------------------------------------------- AI Foundry
resource foundry 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: naming.foundry
  location: location
  kind: 'AIServices'
  sku: { name: 'S0' }
  properties: {
    customSubDomainName: naming.foundry
    publicNetworkAccess: 'Enabled' // switch to 'Disabled' + private endpoint for prod
    disableLocalAuth: false // set true once all access goes through Entra ID tokens
  }
}

@description('Chat / agent model deployment in AI Foundry')
param chatDeployment object = {
  name: 'gpt-4.1'
  model: { format: 'OpenAI', name: 'gpt-4.1', version: '2025-04-14' }
  sku: { name: 'GlobalStandard', capacity: 50 }
}

@description('Embedding deployment used by the RAG pipeline')
param embeddingDeployment object = {
  name: 'text-embedding-3-small'
  model: { format: 'OpenAI', name: 'text-embedding-3-small', version: '1' }
  sku: { name: 'GlobalStandard', capacity: 50 }
}

@description('Text-to-speech deployment')
param ttsDeployment object = {
  name: 'gpt-4o-mini-tts'
  model: { format: 'OpenAI', name: 'gpt-4o-mini-tts', version: '2025-03-16' }
  sku: { name: 'GlobalStandard', capacity: 10 }
}

@description('Speech-to-text deployment')
param sttDeployment object = {
  name: 'gpt-4o-mini-transcribe'
  model: { format: 'OpenAI', name: 'gpt-4o-mini-transcribe', version: '2025-03-16' }
  sku: { name: 'GlobalStandard', capacity: 10 }
}

resource chatModel 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: foundry
  name: chatDeployment.name
  sku: chatDeployment.sku
  properties: { model: chatDeployment.model }
}

resource embeddingModel 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: foundry
  name: embeddingDeployment.name
  dependsOn: [chatModel]
  sku: embeddingDeployment.sku
  properties: { model: embeddingDeployment.model }
}

resource ttsModel 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: foundry
  name: ttsDeployment.name
  dependsOn: [embeddingModel]
  sku: ttsDeployment.sku
  properties: { model: ttsDeployment.model }
}

resource sttModel 'Microsoft.CognitiveServices/accounts/deployments@2025-06-01' = {
  parent: foundry
  name: sttDeployment.name
  dependsOn: [ttsModel]
  sku: sttDeployment.sku
  properties: { model: sttDeployment.model }
}

resource foundryContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundry.id, managedIdentity.id, 'Cognitive Services OpenAI User')
  scope: foundry
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions',
      'a001fd3d-188f-4b5d-821b-7da978bf7442') // Cognitive Services OpenAI User
    principalId: managedIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// ---------------------------------------------------------------- AI Search (RAG vector store)
resource search 'Microsoft.Search/searchServices@2024-06-01-preview' = {
  name: naming.search
  location: location
  sku: { name: 'basic' }
  properties: {
    replicaCount: 1
    partitionCount: 1
    publicNetworkAccess: 'enabled' // switch to 'disabled' + private endpoint for prod
    disableLocalAuth: false // set true once access uses Entra ID (Search Index Data Contributor via AAD)
  }
}

resource searchIndexData 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(search.id, managedIdentity.id, 'Search Index Data Contributor')
  scope: search
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions',
      '8ebe5a00-799e-43f5-93ac-243d3dce84a7') // Search Index Data Contributor
    principalId: managedIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

resource searchServiceContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(search.id, managedIdentity.id, 'Search Service Contributor')
  scope: search
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions',
      '7ca78c08-252a-4471-8644-bb5ff32d4ba0') // Search Service Contributor
    principalId: managedIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// ---------------------------------------------------------------- PostgreSQL (chat memory, metadata)
@description('PostgreSQL admin login (password itself goes to Key Vault, not here)')
param postgresAdminLogin string = 'bankadmin'

resource postgres 'Microsoft.DBforPostgreSQL/flexibleServers@2024-08-01' = {
  name: naming.postgres
  location: location
  sku: { name: 'Standard_B1ms', tier: 'Burstable' }
  properties: {
    version: '16'
    administratorLogin: postgresAdminLogin
    administratorLoginPassword: '<set-via-keyvault-or-az-cli>' // override at deploy time; store in Key Vault
    publicNetworkAccess: 'Enabled' // switch to 'Disabled' + private endpoint for prod
    storage: { storageSizeGB: 32 }
  }
}

resource postgresDb 'Microsoft.DBforPostgreSQL/flexibleServers/databases@2024-08-01' = {
  parent: postgres
  name: 'bankagent'
}

resource postgresFlexibleContributor 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(postgres.id, managedIdentity.id, 'Contributor (db)')
  scope: postgres
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions',
      'b24988ac-6180-42a0-ab88-20f7382dd24c') // Contributor
    principalId: managedIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// ---------------------------------------------------------------- Redis (rate limiting, sessions, cache)
resource redis 'Microsoft.Cache/redis@2024-11-01' = {
  name: naming.redis
  location: location
  properties: {
    sku: { name: 'Basic', family: 'C', capacity: 0 }
    enableNonSslPort: false
    minimumTlsVersion: '1.2'
    publicNetworkAccess: 'Enabled' // switch to 'Disabled' + private endpoint for prod
  }
}

// ---------------------------------------------------------------- Service Bus (async jobs / notifications)
resource serviceBus 'Microsoft.ServiceBus/namespaces@2022-10-01-preview' = {
  name: naming.serviceBus
  location: location
  sku: { name: 'Standard', tier: 'Standard' }
  properties: { publicNetworkAccess: 'Enabled' }
}

resource jobsQueue 'Microsoft.ServiceBus/namespaces/queues@2022-10-01-preview' = {
  parent: serviceBus
  name: 'bank-jobs'
}

resource sbDataSender 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(serviceBus.id, managedIdentity.id, 'Azure Service Bus Data Sender')
  scope: serviceBus
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions',
      '69a216fc-b8fb-44d8-bc22-1f3c2cd27a39') // Azure Service Bus Data Sender
    principalId: managedIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

resource sbDataReceiver 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(serviceBus.id, managedIdentity.id, 'Azure Service Bus Data Receiver')
  scope: serviceBus
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions',
      '4f6d3b9b-027b-4f4c-9142-0e5a2a2247e0') // Azure Service Bus Data Receiver
    principalId: managedIdentity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// ---------------------------------------------------------------- Container Apps
resource containerEnv 'Microsoft.App/managedEnvironments@2024-10-02-preview' = {
  name: naming.containerEnv
  location: location
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logAnalytics.properties.customerId
        sharedKey: logAnalytics.listKeys().primarySharedKey
      }
    }
  }
}

resource bankApp 'Microsoft.App/containerApps@2024-10-02-preview' = {
  name: naming.app
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${managedIdentity.id}': {} }
  }
  properties: {
    managedEnvironmentId: containerEnv.id
    configuration: {
      ingress: {
        external: true
        targetPort: 8195
        transport: 'auto'
        corsPolicy: {
          allowedOrigins: [allowedOrigin]
          allowedMethods: ['GET', 'POST', 'PATCH', 'DELETE', 'OPTIONS']
          allowedHeaders: ['*']
        }
      }
      registries: []
      secrets: [
        { name: 'appinsights-connection-string', value: appInsights.properties.ConnectionString }
      ]
    }
    template: {
      containers: [{
        name: 'bank-app'
        image: containerImage
        resources: { cpu: json('0.5'), memory: '1Gi' }
        env: [
          { name: 'AI_PROVIDER', value: 'azure' }
          { name: 'SPRING_PROFILES_ACTIVE', value: 'azure' }
          { name: 'APPLICATIONINSIGHTS_CONNECTION_STRING', secretRef: 'appinsights-connection-string' }
          { name: 'AZURE_TENANT_ID', value: tenantId }
          { name: 'AZURE_KEY_VAULT_NAME', value: keyVault.name }
          { name: 'AZURE_STORAGE_ACCOUNT_NAME', value: storage.name }
          { name: 'AZURE_SEARCH_ENDPOINT', value: 'https://${naming.search}.search.windows.net' }
          { name: 'AZURE_SEARCH_INDEX_NAME', value: 'bank-knowledge' }
          { name: 'AZURE_POSTGRES_JDBC_URL', value: 'jdbc:postgresql://${naming.postgres}.postgres.database.azure.com:5432/bankagent?sslmode=require' }
          { name: 'BANK_MCP_URL', value: 'https://${naming.mcp}.${containerEnv.properties.defaultDomain}' }
          { name: 'BANK_PORT', value: '8195' }
        ]
      }]
      scale: { minReplicas: 1, maxReplicas: 5 }
    }
  }
}

resource bankMcp 'Microsoft.App/containerApps@2024-10-02-preview' = {
  name: naming.mcp
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${managedIdentity.id}': {} }
  }
  properties: {
    managedEnvironmentId: containerEnv.id
    configuration: {
      ingress: {
        external: false // internal only; the app reaches it over the environment FQDN
        targetPort: 8196
        transport: 'http'
      }
    }
    template: {
      containers: [{
        name: 'bank-mcp'
        image: containerImage
        resources: { cpu: json('0.25'), memory: '512Mi' }
        env: [
          { name: 'SPRING_PROFILES_ACTIVE', value: 'mcp-server' }
          { name: 'BANK_MCP_PORT', value: '8196' }
        ]
      }]
      scale: { minReplicas: 1, maxReplicas: 3 }
    }
  }
}

// ---------------------------------------------------------------- outputs
output appInsightsConnectionString string = appInsights.properties.ConnectionString
output keyVaultName string = keyVault.name
output storageAccountName string = storage.name
output foundryEndpoint string = foundry.properties.endpoint
output searchEndpoint string = 'https://${naming.search}.search.windows.net'
output postgresHost string = '${naming.postgres}.postgres.database.azure.com'
output redisHostName string = redis.properties.hostName
output serviceBusNamespace string = naming.serviceBus
output containerAppFqdn string = bankApp.properties.configuration.ingress.fqdn
output managedIdentityClientId string = managedIdentity.properties.clientId
