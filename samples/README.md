# Clean package consumers

These projects contain **zero** tracing source. Pack-And-Verify.ps1 installs
`Contoso.Observability` from `./artifacts` and asserts public service methods
were woven.

- `CleanCsLib` — old-style C#, packages.config, .NET 4.8
- `CleanVbLib` — old-style VB, packages.config, .NET 4.8
- `CleanVbLib462` — old-style VB, packages.config, .NET 4.6.2, Visual Studio template references (no explicit `mscorlib`)
- `CleanSdkLib` — SDK-style C#, PackageReference, .NET Framework 4.8
- `CleanNet8App` — SDK-style C# console, .NET 8; Pack-And-Verify runs it and checks the emitted spans and the `Contoso__Trace__Enabled` kill switch

Not referenced by `Contoso.Shipments.sln`.
