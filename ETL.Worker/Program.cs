using ETL.Application;
using ETL.Application.Abstractions;
using ETL.Application.Options;
using ETL.Infrastructure;
using ETL.Worker;
using Serilog;

var builder = Host.CreateApplicationBuilder(args);
// Modos de carga del Data Warehouse (por defecto el Worker hace la extracción a staging):
//   Etl:SoloDimensiones = true  -> carga solo las dimensiones.
//   Etl:SoloHechos = true       -> carga solo Fact_Opiniones (requiere dimensiones cargadas).
//   Etl:CargaDataWarehouse = true -> dimensiones y luego hechos, en ese orden.
var cargaCompleta = builder.Configuration.GetValue<bool>("Etl:CargaDataWarehouse");
var cargarDimensiones = cargaCompleta || builder.Configuration.GetValue<bool>("Etl:SoloDimensiones");
var cargarHechos = cargaCompleta || builder.Configuration.GetValue<bool>("Etl:SoloHechos");
var cargaDataWarehouse = cargarDimensiones || cargarHechos;
if (cargaDataWarehouse)
    builder.Configuration["Serilog:WriteTo:1:Args:path"] = cargarHechos ? "logs/etl-hechos-.log" : "logs/etl-dimensiones-.log";

// Logging centralizado: ILogger<T> en todo el código, Serilog como proveedor (consola + archivo).
builder.Services.AddSerilog(config => config.ReadFrom.Configuration(builder.Configuration));

builder.Services.AddInfrastructure(builder.Configuration, cargaDataWarehouse);
if (!cargaDataWarehouse)
{
    builder.Services.AddOptions<EtlOptions>()
        .Bind(builder.Configuration.GetSection(EtlOptions.Seccion))
        .ValidateOnStart();
    builder.Services.AddApplication();
    builder.Services.AddHostedService<ExtractionWorker>();
}

using var host = builder.Build();

try
{
    if (cargaDataWarehouse)
    {
        await host.StartAsync();
        var cancellationToken = host.Services.GetRequiredService<IHostApplicationLifetime>().ApplicationStopping;
        if (cargarDimensiones)
            await host.Services.GetRequiredService<IDimensionLoader>().CargarAsync(cancellationToken);
        if (cargarHechos)
            await host.Services.GetRequiredService<IFactLoader>().CargarAsync(cancellationToken);
        await host.StopAsync();
    }
    else
    {
        await host.RunAsync();
    }
}
catch (Exception ex)
{
    Log.Fatal(ex, "El Worker Service se detuvo por un error no controlado.");
    throw;
}
finally
{
    await Log.CloseAndFlushAsync();
}
