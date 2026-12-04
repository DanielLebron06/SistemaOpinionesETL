USE SistemaOpinionesAnalitica;
GO

IF SCHEMA_ID('dw') IS NULL
    EXEC('CREATE SCHEMA dw');
GO

IF OBJECT_ID('dw.Dim_Cliente', 'U') IS NULL
    CREATE TABLE dw.Dim_Cliente (
        ClienteKey INT IDENTITY PRIMARY KEY,
        IdCliente VARCHAR(20) NOT NULL UNIQUE,
        Nombre NVARCHAR(100) NOT NULL
    );

IF OBJECT_ID('dw.Dim_Producto', 'U') IS NULL
    CREATE TABLE dw.Dim_Producto (
        ProductoKey INT IDENTITY PRIMARY KEY,
        IdProducto VARCHAR(20) NOT NULL UNIQUE,
        Nombre NVARCHAR(150) NOT NULL,
        Categoria NVARCHAR(100) NOT NULL
    );

IF OBJECT_ID('dw.Dim_Fuente', 'U') IS NULL
    CREATE TABLE dw.Dim_Fuente (
        FuenteKey INT IDENTITY PRIMARY KEY,
        TipoFuente VARCHAR(20) NOT NULL,
        NombreFuente VARCHAR(50) NOT NULL,
        Canal VARCHAR(50) NOT NULL,
        UNIQUE (TipoFuente, NombreFuente, Canal)
    );

IF OBJECT_ID('dw.Dim_Tiempo', 'U') IS NULL
    CREATE TABLE dw.Dim_Tiempo (
        TiempoKey INT IDENTITY PRIMARY KEY,
        Fecha DATE NOT NULL UNIQUE,
        Anio SMALLINT NOT NULL,
        Trimestre TINYINT NOT NULL,
        Mes TINYINT NOT NULL,
        Dia TINYINT NOT NULL,
        DiaSemana TINYINT NOT NULL -- 1 = lunes, 7 = domingo
    );

IF OBJECT_ID('dw.Dim_TipoFeedback', 'U') IS NULL
    CREATE TABLE dw.Dim_TipoFeedback (
        TipoFeedbackKey INT IDENTITY PRIMARY KEY,
        NombreTipo NVARCHAR(50) NOT NULL UNIQUE
    );

IF OBJECT_ID('dw.ControlCargaDimensiones', 'U') IS NULL
    CREATE TABLE dw.ControlCargaDimensiones (
        IdEjecucion BIGINT IDENTITY PRIMARY KEY,
        InicioUtc DATETIME2 NOT NULL,
        FinUtc DATETIME2 NOT NULL,
        FilasStaging INT NOT NULL
    );

IF OBJECT_ID('dw.DetalleCargaDimensiones', 'U') IS NULL
    CREATE TABLE dw.DetalleCargaDimensiones (
        IdEjecucion BIGINT NOT NULL REFERENCES dw.ControlCargaDimensiones (IdEjecucion),
        Dimension VARCHAR(30) NOT NULL,
        Insertadas INT NOT NULL,
        Actualizadas INT NOT NULL,
        Total INT NOT NULL,
        PRIMARY KEY (IdEjecucion, Dimension)
    );
GO

CREATE OR ALTER PROCEDURE dw.CargarDimensiones
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @InicioUtc DATETIME2 = SYSUTCDATETIME();
    DECLARE @IdEjecucion BIGINT, @ResultadoBloqueo INT;
    DECLARE @Cambios TABLE (Dimension VARCHAR(30), Operacion VARCHAR(10));

    BEGIN TRY
        BEGIN TRANSACTION;

        EXEC @ResultadoBloqueo = sys.sp_getapplock
            @Resource = 'dw.CargarDimensiones', @LockMode = 'Exclusive',
            @LockOwner = 'Transaction', @LockTimeout = 30000;
        IF @ResultadoBloqueo < 0
            THROW 50001, 'No se pudo obtener el bloqueo de la carga dimensional.', 1;

        -- Una sola copia de las columnas de staging usadas por las dimensiones.
        SELECT TRIM(TipoFuente) AS TipoFuente, TRIM(NombreFuente) AS NombreFuente,
               COALESCE(NULLIF(TRIM(Canal), ''), 'Sin canal') AS Canal,
               CONVERT(date, Fecha) AS Fecha, TRIM(Clasificacion) AS Clasificacion
        INTO #Opiniones
        FROM stg.Opiniones WITH (HOLDLOCK);

        DECLARE @FilasStaging INT = @@ROWCOUNT;
        IF @FilasStaging = 0
            THROW 50002, 'stg.Opiniones está vacía. Ejecute la extracción antes de cargar las dimensiones.', 1;

        -- Los maestros OLTP ya contienen los identificadores normalizados.
        MERGE dw.Dim_Cliente AS d
        USING SistemaOpinionesClientes.dbo.Clientes AS o
            ON d.IdCliente = o.IdCliente COLLATE DATABASE_DEFAULT
        WHEN MATCHED AND d.Nombre <> o.Nombre COLLATE DATABASE_DEFAULT THEN
            UPDATE SET Nombre = o.Nombre
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (IdCliente, Nombre) VALUES (o.IdCliente, o.Nombre)
        OUTPUT 'Dim_Cliente', $action INTO @Cambios;

        MERGE dw.Dim_Producto AS d
        USING SistemaOpinionesClientes.dbo.Productos AS o
            ON d.IdProducto = o.IdProducto COLLATE DATABASE_DEFAULT
        WHEN MATCHED AND (d.Nombre <> o.Nombre COLLATE DATABASE_DEFAULT
                          OR d.Categoria <> o.Categoria COLLATE DATABASE_DEFAULT) THEN
            UPDATE SET Nombre = o.Nombre, Categoria = o.Categoria
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (IdProducto, Nombre, Categoria) VALUES (o.IdProducto, o.Nombre, o.Categoria)
        OUTPUT 'Dim_Producto', $action INTO @Cambios;

        MERGE dw.Dim_Fuente AS d
        USING (SELECT DISTINCT TipoFuente, NombreFuente, Canal FROM #Opiniones) AS o
            ON d.TipoFuente = o.TipoFuente AND d.NombreFuente = o.NombreFuente AND d.Canal = o.Canal
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (TipoFuente, NombreFuente, Canal) VALUES (o.TipoFuente, o.NombreFuente, o.Canal)
        OUTPUT 'Dim_Fuente', $action INTO @Cambios;

        MERGE dw.Dim_Tiempo AS d
        USING (SELECT DISTINCT Fecha FROM #Opiniones WHERE Fecha IS NOT NULL) AS o
            ON d.Fecha = o.Fecha
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (Fecha, Anio, Trimestre, Mes, Dia, DiaSemana)
            VALUES (o.Fecha, YEAR(o.Fecha), DATEPART(quarter, o.Fecha), MONTH(o.Fecha), DAY(o.Fecha),
                    1 + ((DATEDIFF(day, CONVERT(date, '19000101'), o.Fecha) % 7 + 7) % 7))
        OUTPUT 'Dim_Tiempo', $action INTO @Cambios;

        ;WITH Clasificaciones AS (
            SELECT Clasificacion AS Nombre FROM #Opiniones
            UNION ALL
            SELECT TRIM(NombreTipo) COLLATE DATABASE_DEFAULT
            FROM SistemaOpinionesClientes.dbo.TiposFeedback
        ), TiposNormalizados AS (
            SELECT CASE
                WHEN UPPER(Nombre) IN ('POSITIVO', 'POSITIVA') THEN 'Positivo'
                WHEN UPPER(Nombre) IN ('NEGATIVO', 'NEGATIVA') THEN 'Negativo'
                WHEN UPPER(Nombre) IN ('NEUTRAL', 'NEUTRO', 'NEUTRA') THEN 'Neutral'
                ELSE COALESCE(NULLIF(Nombre, ''), 'Sin clasificar')
            END AS NombreTipo
            FROM Clasificaciones
        )
        MERGE dw.Dim_TipoFeedback AS d
        USING (SELECT DISTINCT NombreTipo FROM TiposNormalizados) AS o
            ON d.NombreTipo = o.NombreTipo
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (NombreTipo) VALUES (o.NombreTipo)
        OUTPUT 'Dim_TipoFeedback', $action INTO @Cambios;

        INSERT dw.ControlCargaDimensiones (InicioUtc, FinUtc, FilasStaging)
        VALUES (@InicioUtc, SYSUTCDATETIME(), @FilasStaging);
        SET @IdEjecucion = CONVERT(bigint, SCOPE_IDENTITY());

        INSERT dw.DetalleCargaDimensiones (IdEjecucion, Dimension, Insertadas, Actualizadas, Total)
        SELECT @IdEjecucion, t.Dimension,
               COUNT(CASE WHEN c.Operacion = 'INSERT' THEN 1 END),
               COUNT(CASE WHEN c.Operacion = 'UPDATE' THEN 1 END), t.Total
        FROM (
            SELECT 'Dim_Cliente' AS Dimension, COUNT(*) AS Total FROM dw.Dim_Cliente
            UNION ALL SELECT 'Dim_Producto', COUNT(*) FROM dw.Dim_Producto
            UNION ALL SELECT 'Dim_Fuente', COUNT(*) FROM dw.Dim_Fuente
            UNION ALL SELECT 'Dim_Tiempo', COUNT(*) FROM dw.Dim_Tiempo
            UNION ALL SELECT 'Dim_TipoFeedback', COUNT(*) FROM dw.Dim_TipoFeedback
        ) AS t
        LEFT JOIN @Cambios AS c ON c.Dimension = t.Dimension
        GROUP BY t.Dimension, t.Total;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT IdEjecucion, Dimension, Insertadas, Actualizadas, Total
    FROM dw.DetalleCargaDimensiones
    WHERE IdEjecucion = @IdEjecucion
    ORDER BY Dimension;
END;
GO

-- =====================================================================
-- Tabla de hechos: una fila por opinión (grano = opinión individual).
-- =====================================================================

-- Miembro "desconocido" para las opiniones sin cliente identificado
-- (comentarios sociales anónimos). La carga dimensional no lo modifica.
IF NOT EXISTS (SELECT 1 FROM dw.Dim_Cliente WHERE ClienteKey = 0)
BEGIN
    SET IDENTITY_INSERT dw.Dim_Cliente ON;
    INSERT dw.Dim_Cliente (ClienteKey, IdCliente, Nombre) VALUES (0, 'N/D', N'Cliente no identificado');
    SET IDENTITY_INSERT dw.Dim_Cliente OFF;
END;

IF OBJECT_ID('dw.Fact_Opiniones', 'U') IS NULL
    CREATE TABLE dw.Fact_Opiniones (
        OpinionKey BIGINT IDENTITY PRIMARY KEY,
        FuenteKey INT NOT NULL REFERENCES dw.Dim_Fuente (FuenteKey),
        IdOrigen VARCHAR(50) NOT NULL, -- dimensión degenerada: id de la opinión en su fuente
        ClienteKey INT NOT NULL REFERENCES dw.Dim_Cliente (ClienteKey),
        ProductoKey INT NOT NULL REFERENCES dw.Dim_Producto (ProductoKey),
        TiempoKey INT NOT NULL REFERENCES dw.Dim_Tiempo (TiempoKey),
        TipoFeedbackKey INT NOT NULL REFERENCES dw.Dim_TipoFeedback (TipoFeedbackKey),
        Puntaje TINYINT NULL CHECK (Puntaje BETWEEN 1 AND 5), -- medida; NULL si la fuente no la informa
        FechaCargaUtc DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),
        FechaActualizacionUtc DATETIME2 NULL,
        CONSTRAINT UQ_Fact_Opiniones_Origen UNIQUE (FuenteKey, IdOrigen)
    );

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_Fact_Opiniones_Tiempo')
    CREATE INDEX IX_Fact_Opiniones_Tiempo ON dw.Fact_Opiniones (TiempoKey) INCLUDE (Puntaje);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_Fact_Opiniones_Producto')
    CREATE INDEX IX_Fact_Opiniones_Producto ON dw.Fact_Opiniones (ProductoKey) INCLUDE (Puntaje);

IF OBJECT_ID('dw.ControlCargaHechos', 'U') IS NULL
    CREATE TABLE dw.ControlCargaHechos (
        IdEjecucion BIGINT IDENTITY PRIMARY KEY,
        InicioUtc DATETIME2 NOT NULL,
        FinUtc DATETIME2 NOT NULL,
        FilasStaging INT NOT NULL,
        Duplicadas INT NOT NULL,
        Rechazadas INT NOT NULL,
        SinCambios INT NOT NULL,
        Insertadas INT NOT NULL,
        Actualizadas INT NOT NULL,
        TotalFact INT NOT NULL
    );

IF OBJECT_ID('dw.RechazosCargaHechos', 'U') IS NULL
    CREATE TABLE dw.RechazosCargaHechos (
        IdEjecucion BIGINT NOT NULL REFERENCES dw.ControlCargaHechos (IdEjecucion),
        TipoFuente VARCHAR(20) NOT NULL,
        NombreFuente VARCHAR(50) NOT NULL,
        IdOrigen VARCHAR(50) NOT NULL,
        Motivo VARCHAR(60) NOT NULL,
        PRIMARY KEY (IdEjecucion, TipoFuente, NombreFuente, IdOrigen)
    );
GO

-- Misma regla que CsvLineParser.NormalizarId: quita el prefijo ("C019" -> "19", "P003" -> "3").
CREATE OR ALTER FUNCTION dw.NormalizarId (@Valor VARCHAR(50), @Prefijo CHAR(1))
RETURNS VARCHAR(20)
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @Limpio VARCHAR(50) = NULLIF(TRIM(@Valor), '');
    IF LEN(@Limpio) > 1 AND UPPER(LEFT(@Limpio, 1)) = UPPER(@Prefijo)
        SET @Limpio = TRIM(SUBSTRING(@Limpio, 2, 50));
    RETURN COALESCE(CONVERT(VARCHAR(20), TRY_CONVERT(INT, @Limpio)), CONVERT(VARCHAR(20), @Limpio));
END;
GO

CREATE OR ALTER PROCEDURE dw.CargarHechos
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @InicioUtc DATETIME2 = SYSUTCDATETIME();
    DECLARE @IdEjecucion BIGINT, @ResultadoBloqueo INT;
    DECLARE @FilasStaging INT, @Duplicadas INT, @Rechazadas INT, @Candidatas INT;
    DECLARE @Cambios TABLE (Operacion VARCHAR(10));

    BEGIN TRY
        BEGIN TRANSACTION;

        EXEC @ResultadoBloqueo = sys.sp_getapplock
            @Resource = 'dw.CargarHechos', @LockMode = 'Exclusive',
            @LockOwner = 'Transaction', @LockTimeout = 30000;
        IF @ResultadoBloqueo < 0
            THROW 50011, 'No se pudo obtener el bloqueo de la carga de hechos.', 1;

        IF NOT EXISTS (SELECT 1 FROM dw.Dim_Producto) OR NOT EXISTS (SELECT 1 FROM dw.Dim_Tiempo)
            THROW 50012, 'Las dimensiones están vacías. Ejecute dw.CargarDimensiones antes de cargar los hechos.', 1;

        -- 1. Solo las columnas que necesita el hecho (el texto del comentario no se copia),
        --    con los identificadores normalizados ("C019" -> "19", "P003" -> "3").
        SELECT IdStaging, TRIM(TipoFuente) AS TipoFuente, TRIM(NombreFuente) AS NombreFuente,
               TRIM(IdOrigen) AS IdOrigen,
               COALESCE(NULLIF(TRIM(Canal), ''), 'Sin canal') AS Canal,
               CONVERT(date, Fecha) AS Fecha,
               CASE
                   WHEN UPPER(TRIM(Clasificacion)) IN ('POSITIVO', 'POSITIVA') THEN 'Positivo'
                   WHEN UPPER(TRIM(Clasificacion)) IN ('NEGATIVO', 'NEGATIVA') THEN 'Negativo'
                   WHEN UPPER(TRIM(Clasificacion)) IN ('NEUTRAL', 'NEUTRO', 'NEUTRA') THEN 'Neutral'
                   ELSE COALESCE(NULLIF(TRIM(Clasificacion), ''), 'Sin clasificar')
               END AS TipoFeedback,
               Puntaje,
               dw.NormalizarId(IdCliente, 'C') AS IdCliente,
               dw.NormalizarId(IdProducto, 'P') AS IdProducto,
               ROW_NUMBER() OVER (PARTITION BY TRIM(TipoFuente), TRIM(NombreFuente), TRIM(IdOrigen)
                                  ORDER BY FechaExtraccionUtc DESC, IdStaging DESC) AS Version
        INTO #Staging
        FROM stg.Opiniones WITH (HOLDLOCK);

        SET @FilasStaging = @@ROWCOUNT;
        IF @FilasStaging = 0
            THROW 50013, 'stg.Opiniones está vacía. Ejecute la extracción antes de cargar los hechos.', 1;

        -- 2. Si la misma opinión se extrajo más de una vez, se conserva solo la versión más reciente.
        DELETE FROM #Staging WHERE Version > 1;
        SET @Duplicadas = @@ROWCOUNT;

        -- 3. Búsqueda de claves sustitutas en las dimensiones.
        SELECT s.TipoFuente, s.NombreFuente, s.IdOrigen, s.Puntaje,
               f.FuenteKey,
               CASE WHEN s.IdCliente IS NULL THEN 0 ELSE c.ClienteKey END AS ClienteKey,
               p.ProductoKey, t.TiempoKey, tf.TipoFeedbackKey,
               CASE
                   WHEN f.FuenteKey IS NULL THEN 'Fuente no existe en Dim_Fuente'
                   WHEN s.Fecha IS NULL THEN 'Fecha nula'
                   WHEN t.TiempoKey IS NULL THEN 'Fecha no existe en Dim_Tiempo'
                   WHEN p.ProductoKey IS NULL THEN 'Producto no existe en Dim_Producto'
                   WHEN s.IdCliente IS NOT NULL AND c.ClienteKey IS NULL THEN 'Cliente no existe en Dim_Cliente'
                   WHEN tf.TipoFeedbackKey IS NULL THEN 'Tipo de feedback no existe'
                   WHEN s.Puntaje IS NOT NULL AND s.Puntaje NOT BETWEEN 1 AND 5 THEN 'Puntaje fuera de rango (1-5)'
               END AS Motivo
        INTO #Candidatas
        FROM #Staging AS s
        LEFT JOIN dw.Dim_Fuente AS f
            ON f.TipoFuente = s.TipoFuente AND f.NombreFuente = s.NombreFuente AND f.Canal = s.Canal
        LEFT JOIN dw.Dim_Cliente AS c ON c.IdCliente = s.IdCliente
        LEFT JOIN dw.Dim_Producto AS p ON p.IdProducto = s.IdProducto
        LEFT JOIN dw.Dim_Tiempo AS t ON t.Fecha = s.Fecha
        LEFT JOIN dw.Dim_TipoFeedback AS tf ON tf.NombreTipo = s.TipoFeedback;

        SET @Candidatas = @@ROWCOUNT;
        SELECT @Rechazadas = COUNT(*) FROM #Candidatas WHERE Motivo IS NOT NULL;

        -- 4. Solo se escriben las opiniones nuevas o las que cambiaron; las idénticas se omiten.
        MERGE dw.Fact_Opiniones AS h
        USING (SELECT * FROM #Candidatas WHERE Motivo IS NULL) AS o
            ON h.FuenteKey = o.FuenteKey AND h.IdOrigen = o.IdOrigen
        WHEN MATCHED AND EXISTS (
                SELECT h.ClienteKey, h.ProductoKey, h.TiempoKey, h.TipoFeedbackKey, h.Puntaje
                EXCEPT
                SELECT o.ClienteKey, o.ProductoKey, o.TiempoKey, o.TipoFeedbackKey, o.Puntaje) THEN
            UPDATE SET ClienteKey = o.ClienteKey, ProductoKey = o.ProductoKey, TiempoKey = o.TiempoKey,
                       TipoFeedbackKey = o.TipoFeedbackKey, Puntaje = o.Puntaje,
                       FechaActualizacionUtc = SYSUTCDATETIME()
        WHEN NOT MATCHED BY TARGET THEN
            INSERT (FuenteKey, IdOrigen, ClienteKey, ProductoKey, TiempoKey, TipoFeedbackKey, Puntaje)
            VALUES (o.FuenteKey, o.IdOrigen, o.ClienteKey, o.ProductoKey, o.TiempoKey, o.TipoFeedbackKey, o.Puntaje)
        OUTPUT $action INTO @Cambios;

        -- 5. Bitácora de la ejecución y detalle de los rechazos.
        INSERT dw.ControlCargaHechos (InicioUtc, FinUtc, FilasStaging, Duplicadas, Rechazadas,
                                      SinCambios, Insertadas, Actualizadas, TotalFact)
        SELECT @InicioUtc, SYSUTCDATETIME(), @FilasStaging, @Duplicadas, @Rechazadas,
               @Candidatas - @Rechazadas - COUNT(*),
               COALESCE(SUM(IIF(Operacion = 'INSERT', 1, 0)), 0),
               COALESCE(SUM(IIF(Operacion = 'UPDATE', 1, 0)), 0),
               (SELECT COUNT(*) FROM dw.Fact_Opiniones)
        FROM @Cambios;
        SET @IdEjecucion = CONVERT(bigint, SCOPE_IDENTITY());

        INSERT dw.RechazosCargaHechos (IdEjecucion, TipoFuente, NombreFuente, IdOrigen, Motivo)
        SELECT @IdEjecucion, TipoFuente, NombreFuente, IdOrigen, Motivo
        FROM #Candidatas
        WHERE Motivo IS NOT NULL;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT IdEjecucion, FilasStaging, Duplicadas, Rechazadas, SinCambios, Insertadas, Actualizadas, TotalFact
    FROM dw.ControlCargaHechos
    WHERE IdEjecucion = @IdEjecucion;
END;
GO
