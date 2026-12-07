# Clean package consumers

These projects contain **zero** tracing source. Pack-And-Verify.ps1 installs
`Contoso.Observability` from `./artifacts` and asserts public service methods
were woven.

- `CleanCsLib` — old-style C#, packages.config, .NET 4.8
- `CleanVbLib` — old-style VB, packages.config, .NET 4.8
- `CleanVbLib462` — old-style VB, packages.config, .NET 4.6.2, Visual Studio template references (no explicit `mscorlib`)
- `CleanSdkLib` — SDK-style C#, PackageReference

Not referenced by `Contoso.Shipments.sln`.
