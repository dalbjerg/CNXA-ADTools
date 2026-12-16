# Connexa-ADTools

Practical IT administration utilities by **[Connexa A/S](https://cnxa.dk)**.

A growing collection of tools and scripts for IT administrators working with Microsoft Active Directory, Microsoft Entra ID, hybrid identity and Windows remote desktop environments.

The goal is to simplify everyday administration, automate repetitive tasks and provide practical utilities that can be used from an administrator's workstation.

## Available tools

|Tool|Description|Documentation|
|-|-|-|
|ADSync|Replicate Active Directory before triggering a delta synchronization on a remote Microsoft Entra Connect (formerly Azure AD Connect) server without signing in to the server interactively.|[ADSync](ADSync/)|
|AVD Manager|Monitor and administer Windows RDS and Azure Virtual Desktop sessions and user processes from one portable Windows application.|[AVD Manager](AVDManager/)|

## Getting started

Each tool has its own directory containing documentation, configuration examples, source code and, where available, a compiled executable. Review the requirements and configuration instructions for the individual tool before use. ADSync requires RSAT Active Directory Domain Services Tools on the Windows workstation when AD replication is enabled (the default); see the [ADSync installation instructions](ADSync/#install-rsat).

## Contributions

Bug reports, feature suggestions and pull requests are welcome. Please include relevant environment details and reproduction steps, and never submit credentials or confidential customer information.

## License

See the license supplied with each individual tool. ADSync is distributed under the terms of its [LICENSE](ADSync/LICENSE). Please retain applicable copyright and license notices when redistributing code.

## Disclaimer

These tools are provided as-is, without warranty. Review the source code and test in a non-production environment before deployment. Use only with appropriate authorization.

This project is not affiliated with or endorsed by Microsoft.

