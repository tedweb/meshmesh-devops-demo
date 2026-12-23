# MeshMesh DevOps Demo

Salesforce source for the SDO pipeline: **SDO-DEV → SDO-INT → SDO-UAT → SDO-PROD**.

| Branch | Environment |
|---|---|
| `develop` | SDO-DEV |
| `integration` | SDO-INT |
| `uat` | SDO-UAT |
| `main` | SDO-PROD |

Feature branches: `feature/<JIRA-KEY>-<slug>` (Jira project ST2). Baseline: Apex classes and triggers retrieved from SDO-PROD.
