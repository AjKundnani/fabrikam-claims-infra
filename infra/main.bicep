@description('Primary deployment region')
param location string = resourceGroup().location

@description('Environment tag for cost allocation')
@allowed(['production', 'staging', 'development'])
param environment string = 'production'

@description('Application identifier for tagging')
param applicationName string = 'claims-processor-new'

@secure()
@description('Administrator password for VM resources')
param adminPassword string

@description('Number of VMSS instances for API processing tier')
@minValue(3)
@maxValue(20)
param apiTierInstanceCount int = 4

// ─── Networking ──────────────────────────────────────────────────────────────────

resource vnet 'Microsoft.Network/virtualNetworks@2023-09-01' = {
  name: 'vnet-fabrikam-claims-${environment}'
  location: location
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.50.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'snet-api'
        properties: {
          addressPrefix: '10.50.1.0/24'
          networkSecurityGroup: {
            id: nsgApi.id
          }
        }
      }
      {
        name: 'snet-worker'
        properties: {
          addressPrefix: '10.50.2.0/24'
          networkSecurityGroup: {
            id: nsgWorker.id
          }
        }
      }
      {
        name: 'snet-data'
        properties: {
          addressPrefix: '10.50.3.0/24'
          networkSecurityGroup: {
            id: nsgData.id
          }
        }
      }
    ]
  }
  tags: {
    environment: environment
    application: applicationName
  }
}

resource nsgApi 'Microsoft.Network/networkSecurityGroups@2023-09-01' = {
  name: 'nsg-fabrikam-api-${environment}'
  location: location
  properties: {
    securityRules: [
      {
        name: 'AllowHTTPS'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'AzureLoadBalancer'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '443'
        }
      }
      {
        name: 'DenyAllInbound'
        properties: {
          priority: 4096
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

resource nsgWorker 'Microsoft.Network/networkSecurityGroups@2023-09-01' = {
  name: 'nsg-fabrikam-worker-${environment}'
  location: location
  properties: {
    securityRules: [
      {
        name: 'DenyAllInbound'
        properties: {
          priority: 4096
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourceAddressPrefix: '*'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '*'
        }
      }
    ]
  }
}

resource nsgData 'Microsoft.Network/networkSecurityGroups@2023-09-01' = {
  name: 'nsg-fabrikam-data-${environment}'
  location: location
  properties: {
    securityRules: [
      {
        name: 'AllowSQLFromWorker'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: '10.50.2.0/24'
          sourcePortRange: '*'
          destinationAddressPrefix: '*'
          destinationPortRange: '1433'
        }
      }
    ]
  }
}

// ─── API Processing Tier (VMSS) ─────────────────────────────────────────────

resource vmssApiTier 'Microsoft.Compute/virtualMachineScaleSets@2024-03-01' = {
  zones: ['1', '2', '3']

  name: 'vmss-fabrikam-api-${environment}'
  location: location
  sku: {
    name: 'Standard_D8s_v5'
    tier: 'Standard'
    capacity: apiTierInstanceCount
  }
  properties: {
    overprovision: false
    upgradePolicy: {
      mode: 'Rolling'
      rollingUpgradePolicy: {
        maxBatchInstancePercent: 25
        maxUnhealthyInstancePercent: 25
        maxUnhealthyUpgradedInstancePercent: 5
        pauseTimeBetweenBatches: 'PT5S'
      }
    }
    virtualMachineProfile: {
      storageProfile: {
        imageReference: {
          publisher: 'MicrosoftWindowsServer'
          offer: 'WindowsServer'
          sku: '2022-datacenter-azure-edition'
          version: 'latest'
        }
        osDisk: {
          createOption: 'FromImage'
          caching: 'ReadWrite'
          managedDisk: {
            storageAccountType: 'Premium_LRS'
          }
        }
      }
      osProfile: {
        computerNamePrefix: 'apivm'
        adminUsername: 'fabrikamAdmin'
        adminPassword: adminPassword
        windowsConfiguration: {
          enableAutomaticUpdates: true
          patchSettings: {
            patchMode: 'AutomaticByPlatform'
            assessmentMode: 'AutomaticByPlatform'
          }
        }
      }
      networkProfile: {
        networkInterfaceConfigurations: [
          {
            name: 'nic-api'
            properties: {
              primary: true
              ipConfigurations: [
                {
                  name: 'ipconfig1'
                  properties: {
                    subnet: {
                      id: vnet.properties.subnets[0].id
                    }
                    loadBalancerBackendAddressPools: [
                      {
                        id: lbApi.properties.backendAddressPools[0].id
                      }
                    ]
                  }
                }
              ]
            }
          }
        ]
      }
      extensionProfile: {
        extensions: [
          {
            name: 'HealthExtension'
            properties: {
              publisher: 'Microsoft.ManagedServices'
              type: 'ApplicationHealthWindows'
              typeHandlerVersion: '1.0'
              autoUpgradeMinorVersion: true
              settings: {
                protocol: 'https'
                port: 443
                requestPath: '/api/health'
                intervalInSeconds: 5
                numberOfProbes: 1
              }
            }
          }
        ]
      }
    }
    automaticRepairsPolicy: {
      enabled: true
      gracePeriod: 'PT10M'
    }
  }
  tags: {
    environment: environment
    application: applicationName
    tier: 'api'
  }
}

// ─── Load Balancer for API Tier ──────────────────────────────────────────────

resource lbApi 'Microsoft.Network/loadBalancers@2023-09-01' = {
  name: 'lb-fabrikam-api-${environment}'
  location: location
  sku: {
    name: 'Standard'
    tier: 'Regional'
  }
  properties: {
    frontendIPConfigurations: [
      {
        name: 'fe-api'
        properties: {
          subnet: {
            id: vnet.properties.subnets[0].id
          }
          privateIPAllocationMethod: 'Dynamic'
        }
      }
    ]
    backendAddressPools: [
      {
        name: 'be-api-pool'
      }
    ]
    healthProbes: [
      {
        name: 'probe-api-https'
        properties: {
          protocol: 'Https'
          port: 443
          requestPath: '/api/health'
          intervalInSeconds: 5
          numberOfProbes: 2
        }
      }
    ]
    loadBalancingRules: [
      {
        name: 'rule-api-https'
        properties: {
          frontendIPConfiguration: {
            id: resourceId('Microsoft.Network/loadBalancers/frontendIPConfigurations', 'lb-fabrikam-api-${environment}', 'fe-api')
          }
          backendAddressPool: {
            id: resourceId('Microsoft.Network/loadBalancers/backendAddressPools', 'lb-fabrikam-api-${environment}', 'be-api-pool')
          }
          probe: {
            id: resourceId('Microsoft.Network/loadBalancers/probes', 'lb-fabrikam-api-${environment}', 'probe-api-https')
          }
          protocol: 'Tcp'
          frontendPort: 443
          backendPort: 443
          enableFloatingIP: false
          idleTimeoutInMinutes: 4
        }
      }
    ]
  }
}

// ─── Claims Worker VM (Stateful) ─────────────────────────────────────────────

resource nicWorker 'Microsoft.Network/networkInterfaces@2023-09-01' = {
  name: 'nic-vm-claims-worker-01'
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: {
            id: vnet.properties.subnets[1].id
          }
          privateIPAllocationMethod: 'Dynamic'
        }
      }
    ]
  }
}

resource vmClaimsWorker 'Microsoft.Compute/virtualMachines@2024-03-01' = {
  name: 'vm-claims-worker-01'
  location: location
  properties: {
    hardwareProfile: {
      vmSize: 'Standard_E16s_v5'
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: '2022-datacenter-azure-edition'
        version: 'latest'
      }
      osDisk: {
        name: 'osdisk-vm-claims-worker-01'
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'Premium_LRS'
        }
      }
      dataDisks: [
        {
          lun: 0
          name: 'datadisk-claims-queue-01'
          createOption: 'Empty'
          diskSizeGB: 1024
          managedDisk: {
            storageAccountType: 'Premium_LRS'
          }
        }
        {
          lun: 1
          name: 'datadisk-claims-archive-01'
          createOption: 'Empty'
          diskSizeGB: 2048
          managedDisk: {
            storageAccountType: 'StandardSSD_LRS'
          }
        }
      ]
    }
    osProfile: {
      computerName: 'clmworker01'
      adminUsername: 'fabrikamAdmin'
      adminPassword: adminPassword
      windowsConfiguration: {
        enableAutomaticUpdates: true
        patchSettings: {
          patchMode: 'AutomaticByPlatform'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nicWorker.id
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
  tags: {
    environment: environment
    application: applicationName
    tier: 'worker'
    dataClassification: 'PHI'
    costCenter: 'CC-8100'
  }
}

// ─── Data Tier VM (SQL Server) ───────────────────────────────────────────────

resource nicSql 'Microsoft.Network/networkInterfaces@2023-09-01' = {
  name: 'nic-vm-claims-sql-01'
  location: location
  properties: {
    ipConfigurations: [
      {
        name: 'ipconfig1'
        properties: {
          subnet: {
            id: vnet.properties.subnets[2].id
          }
          privateIPAllocationMethod: 'Static'
          privateIPAddress: '10.50.3.10'
        }
      }
    ]
  }
}

resource vmSql 'Microsoft.Compute/virtualMachines@2024-03-01' = {
  name: 'vm-claims-sql-01'
  location: location
  properties: {
    hardwareProfile: {
      vmSize: 'Standard_E32s_v5'
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftSQLServer'
        offer: 'sql2022-ws2022'
        sku: 'enterprise-gen2'
        version: 'latest'
      }
      osDisk: {
        name: 'osdisk-vm-claims-sql-01'
        createOption: 'FromImage'
        managedDisk: {
          storageAccountType: 'Premium_LRS'
        }
      }
      dataDisks: [
        {
          lun: 0
          name: 'datadisk-sqldata-01'
          createOption: 'Empty'
          diskSizeGB: 2048
          caching: 'ReadOnly'
          managedDisk: {
            storageAccountType: 'Premium_LRS'
          }
        }
        {
          lun: 1
          name: 'datadisk-sqllog-01'
          createOption: 'Empty'
          diskSizeGB: 512
          caching: 'None'
          managedDisk: {
            storageAccountType: 'Premium_LRS'
          }
        }
        {
          lun: 2
          name: 'datadisk-sqltempdb-01'
          createOption: 'Empty'
          diskSizeGB: 256
          caching: 'ReadWrite'
          managedDisk: {
            storageAccountType: 'Premium_LRS'
          }
        }
      ]
    }
    osProfile: {
      computerName: 'clmsql01'
      adminUsername: 'fabrikamAdmin'
      adminPassword: adminPassword
      windowsConfiguration: {
        enableAutomaticUpdates: false
        patchSettings: {
          patchMode: 'Manual'
        }
      }
    }
    networkProfile: {
      networkInterfaces: [
        {
          id: nicSql.id
        }
      ]
    }
    diagnosticsProfile: {
      bootDiagnostics: {
        enabled: true
      }
    }
  }
  tags: {
    environment: environment
    application: applicationName
    tier: 'data'
    dataClassification: 'PHI'
    costCenter: 'CC-8100'
    backupRequired: 'true'
  }
}
