using ETL.Dashboard;

// Tablero de indicadores de satisfacción.
// Lee el Data Warehouse (vista dw.vw_Opiniones) y publica los indicadores en JSON;
// la página wwwroot/index.html los dibuja con Chart.js.
var builder = WebApplication.CreateBuilder(args);

var cadena = builder.Configuration.GetConnectionString("DataWarehouse")
    ?? throw new InvalidOperationException("Falta la cadena de conexión 'DataWarehouse'.");

builder.Services.AddSingleton(new IndicadoresRepository(cadena));

var app = builder.Build();

app.UseDefaultFiles();
app.UseStaticFiles();

app.MapGet("/api/filtros", async (IndicadoresRepository repo, CancellationToken ct) =>
    Results.Ok(await repo.ObtenerFiltrosAsync(ct)));

app.MapGet("/api/indicadores", async (IndicadoresRepository repo, string? fuente, string? categoria, int? anio, CancellationToken ct) =>
    Results.Ok(await repo.ObtenerIndicadoresAsync(new Filtro(fuente, categoria, anio), ct)));

app.Run();
