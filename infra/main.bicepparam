using './main.bicep'

param environment = 'production'
param applicationName = 'claims-processor'
param apiTierInstanceCount = 4
param adminPassword = readEnvironmentVariable('ADMIN_PASSWORD', '')
