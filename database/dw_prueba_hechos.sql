USE SistemaOpinionesAnalitica;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

-- Prueba de filtros de dw.CargarHechos. Todo ocurre dentro de una transacción
-- que se revierte al final, por lo que el Data Warehouse queda igual que antes.
BEGIN TRANSACTION;

-- 1) La encuesta 1 vuelve a llegar con otro puntaje: es la misma opinión (duplicada en staging)
--    y la versión más reciente debe ACTUALIZAR el hecho existente.
INSERT stg.Opiniones (LoteId, TipoFuente, NombreFuente, IdOrigen, IdCliente, IdProducto, Fecha, Comentario, Clasificacion, Puntaje, Canal)
SELECT NEWID(), TipoFuente, NombreFuente, IdOrigen, IdCliente, IdProducto, Fecha, Comentario, 'Positiva', 5, Canal
FROM stg.Opiniones WHERE TipoFuente = 'CSV' AND IdOrigen = '1';

-- 2) Opiniones nuevas: una válida (se INSERTA) y tres inválidas (se RECHAZAN).
INSERT stg.Opiniones (LoteId, TipoFuente, NombreFuente, IdOrigen, IdCliente, IdProducto, Fecha, Comentario, Clasificacion, Puntaje, Canal)
VALUES (NEWID(), 'CSV', 'EncuestasInternas', 'PRUEBA-1', '1001', '10', '2025-01-15', N'Prueba válida', 'Positiva', 4, 'EncuestaInterna'),
       (NEWID(), 'CSV', 'EncuestasInternas', 'PRUEBA-2', '1001', '99999', '2025-01-15', N'Producto inexistente', 'Positiva', 4, 'EncuestaInterna'),
       (NEWID(), 'CSV', 'EncuestasInternas', 'PRUEBA-3', '1001', '10', NULL, N'Sin fecha', 'Neutra', 3, 'EncuestaInterna'),
       (NEWID(), 'CSV', 'EncuestasInternas', 'PRUEBA-4', '1001', '10', '2025-01-15', N'Puntaje inválido', 'Negativa', 9, 'EncuestaInterna');

EXEC dw.CargarHechos;

SELECT r.IdOrigen, r.Motivo
FROM dw.RechazosCargaHechos AS r
WHERE r.IdEjecucion = (SELECT MAX(IdEjecucion) FROM dw.ControlCargaHechos)
ORDER BY r.IdOrigen;

ROLLBACK TRANSACTION;

SELECT COUNT(*) AS FilasFactDespuesDeRevertir FROM dw.Fact_Opiniones;
