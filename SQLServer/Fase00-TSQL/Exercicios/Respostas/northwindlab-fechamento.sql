

--#################################################################################################################################--
--##                                                                                                                             ##--
--##  Como executar:                                                                                                             ##--
--##                                                                                                                             ##--
--##  - A secao 00 recria o NorthwindLab do zero. Ela e o "reset" do laboratorio, sendo rodada sempre que os dados estragarem    ##--
--##                                                                                                                             ##--
--##  - Cada etapa deve ser executada em ordem, com excecao da etapas 04, que precisa vir antes da 11 (trigger)                  ##--
--##    e da 05, que precisa vir antes da 12 (permissoes)                                                                        ##--
--##                                                                                                                             ##--
--##  - As secoes 13 e 14 usam varias janelas. Os blocos de cada janela estao comentados e marcados                              ##--
--##                                                                                                                             ##--
--##  - No SSMS as opções SET ja estao corretas                                                                                  ##--
--##                                                                                                                             ##--
--##  - No sqlcmd use -I (QUOTED_IDENTIFIER ON): Uma procedure criada com QUOTED_IDENTIFIER OFF falha com o erro 1934 ao gravar  ##-- 
--##    em tabelas usadas por view indexada                                                                                      ##--
--##                                                                                                                             ##--
--#################################################################################################################################--


USE [master]
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 00 (Preparacao do ambiente)
------------------------------------------------------------------------------------------------------------------------------------------

-- O banco Northwind precisa existir na instancia, mas se nao existir, a restauracao ocorre a partir do northwind.bak original
-- Esse backup e de SQL Server 2005. O SQL Server 2022 converte o banco para a versao mais atual durante o restore
IF DB_ID(N'Northwind') IS NULL
BEGIN
	DECLARE @OrigBackupDir NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(260)),
	        @OrigDataDir   NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultDataPath')   AS NVARCHAR(260)),
	        @OrigLogDir    NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultLogPath')    AS NVARCHAR(260));

	IF RIGHT(@OrigBackupDir, 1) <> N'\' SET @OrigBackupDir += N'\';
	IF RIGHT(@OrigDataDir, 1)   <> N'\' SET @OrigDataDir   += N'\';
	IF RIGHT(@OrigLogDir, 1)    <> N'\' SET @OrigLogDir    += N'\';

	DECLARE @OrigBak NVARCHAR(260) = @OrigBackupDir + N'northwind.bak',
	        @OrigMdf NVARCHAR(260) = @OrigDataDir   + N'Northwind.mdf',
	        @OrigLdf NVARCHAR(260) = @OrigLogDir    + N'Northwind_log.ldf';

	RESTORE DATABASE Northwind FROM DISK = @OrigBak WITH MOVE N'Northwind' TO @OrigMdf, MOVE N'Northwind_log' TO @OrigLdf, RECOVERY, STATS = 25;
END;
GO

-- Faz um Backup COPY_ONLY do Northwind
-- O FORMAT/INIT aqui garante um unico backup set no arquivo, e o CHECKSUM valida as paginas durante a leitura
DECLARE @BackupDir NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(260));
IF RIGHT(@BackupDir, 1) <> N'\' SET @BackupDir += N'\';

DECLARE @Bak NVARCHAR(260) = @BackupDir + N'Northwind_CopyOnly.bak';

BACKUP DATABASE Northwind TO DISK = @Bak WITH COPY_ONLY, FORMAT, INIT, CHECKSUM, COMPRESSION, STATS = 25, NAME = N'Northwind - COPY_ONLY para o NorthwindLab';

RESTORE VERIFYONLY FROM DISK = @Bak WITH CHECKSUM;
GO

-- Restore como NorthwindLab
USE [master]
GO

DECLARE @BackupDir NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(260)),
        @DataDir   NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultDataPath')   AS NVARCHAR(260)),
        @LogDir    NVARCHAR(260) = CAST(SERVERPROPERTY('InstanceDefaultLogPath')    AS NVARCHAR(260));

IF RIGHT(@BackupDir, 1) <> N'\' SET @BackupDir += N'\';
IF RIGHT(@DataDir, 1)   <> N'\' SET @DataDir   += N'\';
IF RIGHT(@LogDir, 1)    <> N'\' SET @LogDir    += N'\';

DECLARE @Bak NVARCHAR(260) = @BackupDir + N'Northwind_CopyOnly.bak',
        @Mdf NVARCHAR(260) = @DataDir   + N'NorthwindLab.mdf',
        @Ldf NVARCHAR(260) = @LogDir    + N'NorthwindLab_log.ldf';

-- Derruba as conexoes abertas, desfaz suas transacoes, para o restore conseguir acesso exclusivo
IF DB_ID(N'NorthwindLab') IS NOT NULL
	ALTER DATABASE NorthwindLab SET SINGLE_USER WITH ROLLBACK IMMEDIATE;

-- WITH MOVE usa os nomes logicos do backup (Northwind / Northwind_log) e da nomes físicos proprios ao laboratorio
-- Sem o uso do termo MOVE, o restore tentaria gravar em cima do Northwind.mdf, que esta em uso, e falharia
RESTORE DATABASE NorthwindLab FROM DISK = @Bak WITH FILE = 1, MOVE N'Northwind' TO @Mdf, MOVE N'Northwind_log' TO @Ldf, REPLACE, RECOVERY, CHECKSUM, STATS = 25;
GO

ALTER DATABASE NorthwindLab SET MULTI_USER;

ALTER DATABASE NorthwindLab MODIFY FILE (NAME = N'Northwind',     NEWNAME = N'NorthwindLab');
ALTER DATABASE NorthwindLab MODIFY FILE (NAME = N'Northwind_log', NEWNAME = N'NorthwindLab_log');

-- O banco veio do 2005: compatibilidade 100 e TORN_PAGE_DETECTION. Trazemos para o padrão atual.
ALTER DATABASE NorthwindLab SET COMPATIBILITY_LEVEL = 160;
ALTER DATABASE NorthwindLab SET PAGE_VERIFY CHECKSUM;
ALTER DATABASE NorthwindLab SET RECOVERY SIMPLE;

-- Dono explícito: sem isso, o dono vira o login que fez o restore
ALTER AUTHORIZATION ON DATABASE::NorthwindLab TO sa;
GO

-- Recupera o usuario logado com SUSER_SNAME()
SELECT [name],
       state_desc,
       user_access_desc,
       [compatibility_level],
       recovery_model_desc,
       page_verify_option_desc,
       SUSER_SNAME(owner_sid) AS owner_name
  FROM sys.databases
 WHERE name = N'NorthwindLab';

SELECT [name], 
       physical_name, 
	   [type_desc]
  FROM NorthwindLab.sys.database_files;
GO

USE NorthwindLab;
GO

-- Depois de restaurar o banco, valida integridade e estatisticas.
DBCC CHECKDB WITH NO_INFOMSGS, ALL_ERRORMSGS;
EXEC sys.sp_updatestats;
GO

-- Aqui e apenas uma "trava de segurança", caso o USE acima falhar (Frescura? Sim! Mas e bom evitar problemas...)
-- SET NOEXEC ON impede que todos os lotes seguintes executem, ate alguem rodar um SET NOEXEC OFF
IF DB_NAME() <> N'NorthwindLab'
BEGIN
	RAISERROR(N'Contexto errado: este script só roda no NorthwindLab. Execução interrompida.', 16, 1);
	SET NOEXEC ON;
END;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 01
------------------------------------------------------------------------------------------------------------------------------------------

IF SCHEMA_ID(N'dba') IS NULL
	EXEC (N'CREATE SCHEMA dba AUTHORIZATION dbo');
GO

-- HOST_NAME() e informado pelo cliente e pode ser falsificado. Serve para diagnostico, nao para auditoria
IF OBJECT_ID(N'dba.ErrorLog', N'U') IS NULL
	CREATE TABLE dba.ErrorLog
	(
		ErrorLogID     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_ErrorLog PRIMARY KEY CLUSTERED,
		ErrorDate      DATETIME2(3) NOT NULL CONSTRAINT DF_ErrorLog_ErrorDate DEFAULT (SYSDATETIME()),
		LoginName      SYSNAME NOT NULL CONSTRAINT DF_ErrorLog_LoginName DEFAULT (ORIGINAL_LOGIN()),
		HostName       NVARCHAR(128) NULL CONSTRAINT DF_ErrorLog_HostName DEFAULT (HOST_NAME()),
		DatabaseName   SYSNAME NOT NULL CONSTRAINT DF_ErrorLog_DatabaseName DEFAULT (DB_NAME()),
		ErrorNumber    INT NOT NULL,
		ErrorSeverity  INT NULL,
		ErrorState     INT NULL,
		ErrorProcedure NVARCHAR(128) NULL,
		ErrorLine      INT NULL,
		ErrorMessage   NVARCHAR(4000) NOT NULL
	);
GO

CREATE OR ALTER PROCEDURE dba.usp_LogError
	@ErrorLogID INT = NULL OUTPUT
AS
BEGIN
	SET NOCOUNT ON;

	SET @ErrorLogID = NULL;

	IF ERROR_NUMBER() IS NULL
		RETURN;

	-- Se XACT_STATE() = -1, nenhuma escrita e aceita ate o rollback. Rollback primeiro, log depois
	IF XACT_STATE() = -1
	BEGIN
		PRINT N'dba.usp_LogError: transação não confirmável. Faça o rollback antes de registrar o erro.';
		RETURN;
	END;

	BEGIN TRY
		INSERT INTO dba.ErrorLog (ErrorNumber, ErrorSeverity, ErrorState, ErrorProcedure, ErrorLine, ErrorMessage)
		VALUES (ERROR_NUMBER(), ERROR_SEVERITY(), ERROR_STATE(), ERROR_PROCEDURE(), ERROR_LINE(), ERROR_MESSAGE());

		SET @ErrorLogID = CAST(SCOPE_IDENTITY() AS INT);
	END TRY
	BEGIN CATCH
		-- Se a gravacao falhar, apenas avisa e devolve o controle.
		PRINT N'dba.usp_LogError: falha ao gravar o log: ' + ERROR_MESSAGE();
	END CATCH;
END;
GO

-- Teste
BEGIN TRY
	SELECT 1 / 0 AS Erro;
END TRY
BEGIN CATCH
	EXEC dba.usp_LogError;
END CATCH;

SELECT TOP (5) * FROM dba.ErrorLog ORDER BY ErrorLogID DESC;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 02
------------------------------------------------------------------------------------------------------------------------------------------

DROP TABLE IF EXISTS dbo.XactTest;
CREATE TABLE dbo.XactTest
(
	ID        INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_XactTest PRIMARY KEY,
	Note      VARCHAR(100) NOT NULL,
	CreatedAt DATETIME2(3) NOT NULL CONSTRAINT DF_XactTest_CreatedAt DEFAULT (SYSDATETIME())
);
GO

CREATE OR ALTER PROCEDURE dbo.usp_Template
	@Divisor INT = 1
AS
BEGIN
	-- NOCOUNT: sem as mensagens "(n linhas afetadas)", que alguns drivers confundem com result sets
	-- XACT_ABORT: qlqr erro (ate mesmo timeout do cliente) desfaz a transação
	SET NOCOUNT ON;
	SET XACT_ABORT ON;

	BEGIN TRY
		BEGIN TRAN;

		INSERT INTO dbo.XactTest (Note) VALUES ('usp_Template: antes do erro');
		INSERT INTO dbo.XactTest (Note) VALUES (CONCAT('usp_Template: 100 / ', @Divisor, ' = ', 100 / @Divisor));

		COMMIT;
	END TRY
	BEGIN CATCH
		IF @@TRANCOUNT > 0
			ROLLBACK;

		EXEC dba.usp_LogError;

		THROW;
	END CATCH;
END;
GO

-- Teste 01: Divisao por zero SEM XACT_ABORT (e sem TRY/CATCH)
-- A transacao continua aberta e o lote segue executando
TRUNCATE TABLE dbo.XactTest;
SET XACT_ABORT OFF;

BEGIN TRAN;
	INSERT INTO dbo.XactTest (Note) VALUES ('2.1: antes do erro');
	SELECT 1 / 0 AS Erro;
	INSERT INTO dbo.XactTest (Note) VALUES ('2.1: depois do erro');
	SELECT @@TRANCOUNT AS [@@TRANCOUNT], XACT_STATE() AS [XACT_STATE()];
COMMIT;

SELECT * FROM dbo.XactTest;
GO

-- Teste 02: O mesmo erro, mas com XACT_ABORT ON
-- O lote inteiro e abortado e a transação e desfeita
TRUNCATE TABLE dbo.XactTest;
SET XACT_ABORT ON;

BEGIN TRAN;
	INSERT INTO dbo.XactTest (Note) VALUES ('2.2: antes do erro');
	SELECT 1 / 0 AS Erro;
	INSERT INTO dbo.XactTest (Note) VALUES ('2.2: depois do erro');
	SELECT @@TRANCOUNT AS [@@TRANCOUNT];
COMMIT;
GO

SELECT @@TRANCOUNT AS [@@TRANCOUNT], XACT_STATE() AS [XACT_STATE()];

SELECT * FROM dbo.XactTest;

SET XACT_ABORT OFF;
GO

-- Dentro de TRY/CATCH a diferença aparece no XACT_STATE(): 1 (confirmável) sem XACT_ABORT, -1 (condenada) com ele.
SET XACT_ABORT OFF;
BEGIN TRY
	BEGIN TRAN;
	SELECT 1 / 0 AS Erro;
END TRY
BEGIN CATCH
	SELECT 'XACT_ABORT OFF' AS Modo, @@TRANCOUNT AS [@@TRANCOUNT], XACT_STATE() AS [XACT_STATE()];
	IF @@TRANCOUNT > 0 ROLLBACK;
END CATCH;

SET XACT_ABORT ON;
BEGIN TRY
	BEGIN TRAN;
	SELECT 1 / 0 AS Erro;
END TRY
BEGIN CATCH
	SELECT 'XACT_ABORT ON' AS Modo, @@TRANCOUNT AS [@@TRANCOUNT], XACT_STATE() AS [XACT_STATE()];
	IF @@TRANCOUNT > 0 ROLLBACK;
END CATCH;
SET XACT_ABORT OFF;
GO

-- O template com erro: nada fica gravado, nada fica aberto, o erro chega ao chamador e fica registrado no log.
TRUNCATE TABLE dbo.XactTest;
EXEC dbo.usp_Template @Divisor = 0;
GO
SELECT @@TRANCOUNT AS [@@TRANCOUNT];

SELECT * FROM dbo.XactTest;

  SELECT TOP 1 
         ErrorNumber, 
  	     ErrorProcedure, 
  	     ErrorLine, 
  	     ErrorMessage 
    FROM dba.ErrorLog 
ORDER BY ErrorLogID DESC;
GO

-- Teste 03: CATCH sem o THROW final (o erro e "engolido"...)
CREATE OR ALTER PROCEDURE dbo.usp_Template_NoThrow
	@Divisor INT = 1
AS
BEGIN
	SET NOCOUNT ON;
	SET XACT_ABORT ON;

	BEGIN TRY
		BEGIN TRAN;
		INSERT INTO dbo.XactTest (Note) 
		VALUES (CONCAT('usp_Template_NoThrow: 100 / ', @Divisor, ' = ', 100 / @Divisor));
		COMMIT;
	END TRY
	BEGIN CATCH
		IF @@TRANCOUNT > 0
			ROLLBACK;

		EXEC dba.usp_LogError;
		-- sem THROW
	END CATCH;
END;
GO

-- Sem o THROW, a unica pista confiável e a linha no dba.ErrorLog
DECLARE @rc INT;
BEGIN TRY
	EXEC @rc = dbo.usp_Template_NoThrow @Divisor = 0;
	SELECT N'Chamador: nenhum erro recebido' AS Resultado, @rc AS ReturnCode;
END TRY
BEGIN CATCH
	SELECT N'Chamador: erro recebido' AS Resultado, ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;

-- Com o THROW (template), o CATCH do chamador recebe o erro original, com numero e mensagem
BEGIN TRY
	EXEC @rc = dbo.usp_Template @Divisor = 0;
	SELECT N'Chamador: nenhum erro recebido' AS Resultado, @rc AS ReturnCode;
END TRY
BEGIN CATCH
	SELECT N'Chamador: erro recebido' AS Resultado, ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 03
------------------------------------------------------------------------------------------------------------------------------------------

-- Variaveis de tabela nao participam de transacoes de usuario, mas as tabelas temporarias participam
DECLARE @TableVar TABLE (ID INT);

DROP TABLE IF EXISTS #TempTable;
CREATE TABLE #TempTable (ID INT);

BEGIN TRAN;
	INSERT INTO @TableVar  (ID) VALUES (1), (2), (3);
	INSERT INTO #TempTable (ID) VALUES (1), (2), (3);
ROLLBACK;

   SELECT 'Variável de tabela' AS Origem, 
          COUNT(*)             AS LinhasDepoisDoRollback 
     FROM @TableVar

UNION ALL

   SELECT 'Tabela temporária', 
          COUNT(*) 
	 FROM #TempTable;

DROP TABLE #TempTable;
GO

-- Aplicacao: guardar o lote que estava sendo processado e grava-lo junto com o erro, depois do rollback
IF OBJECT_ID(N'dba.ErrorLogRow', N'U') IS NULL
BEGIN
	CREATE TABLE dba.ErrorLogRow
	(
		ErrorLogRowID INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_ErrorLogRow PRIMARY KEY CLUSTERED,
		ErrorLogID    INT NOT NULL CONSTRAINT FK_ErrorLogRow_ErrorLog REFERENCES dba.ErrorLog (ErrorLogID),
		RowKey        NVARCHAR(100) NOT NULL,
		RowInfo       NVARCHAR(400) NULL
	);

	-- FK sem indice: prato cheio para scan e bloqueio
	CREATE INDEX IX_ErrorLogRow_ErrorLogID ON dba.ErrorLogRow (ErrorLogID);  
END;
GO

-- Baixa de estoque em lote: o produto de ID = 8 tem 06 unidades, e o lote pede 10, forcando violacao da CK_UnitsInStock
DECLARE @Lote TABLE 
(
	ProductID INT PRIMARY KEY, 
	Quantity  SMALLINT NOT NULL
);
DECLARE @ErrorLogID INT;

SET XACT_ABORT ON;
BEGIN TRY
	BEGIN TRAN;

	-- O lote precisa ser montado dentro da transacao, pra poder ser usado no caso de rollback
	INSERT INTO @Lote (ProductID, Quantity) VALUES (1, 5), (2, 5), (8, 10);

	UPDATE p
	   SET p.UnitsInStock = p.UnitsInStock - l.Quantity
	  FROM dbo.Products p
	  JOIN @Lote        l ON l.ProductID = p.ProductID;

	COMMIT;
END TRY
BEGIN CATCH
	IF @@TRANCOUNT > 0
		ROLLBACK;

	EXEC dba.usp_LogError @ErrorLogID = @ErrorLogID OUTPUT;

	IF @ErrorLogID IS NOT NULL
		INSERT INTO dba.ErrorLogRow (ErrorLogID, RowKey, RowInfo)
		   SELECT @ErrorLogID,
		          CONCAT(N'ProductID=', l.ProductID),
		          CONCAT(N'Quantity=', l.Quantity, N'; UnitsInStock=', p.UnitsInStock)
		     FROM @Lote             l
		LEFT JOIN dbo.Products      p ON p.ProductID = l.ProductID;
END CATCH;
SET XACT_ABORT OFF;

SELECT e.ErrorLogID, 
       e.ErrorNumber, 
	   e.ErrorMessage, 
	   r.RowKey, 
	   r.RowInfo
  FROM dba.ErrorLog    e
  JOIN dba.ErrorLogRow r ON r.ErrorLogID = e.ErrorLogID
 WHERE e.ErrorLogID = @ErrorLogID;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 04
------------------------------------------------------------------------------------------------------------------------------------------

-- Sem FK para a tabela Products e sem CHECK de proposito
-- A tabela de destino de um OUTPUT INTO nao pode estar em nenhum lado de uma FK, nem ter CHECK habilitado ou trigger habilitado
IF OBJECT_ID(N'dbo.PriceHistory', N'U') IS NULL
BEGIN
	CREATE TABLE dbo.PriceHistory
	(
		PriceHistoryID INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_PriceHistory PRIMARY KEY CLUSTERED,
		ProductID      INT NOT NULL,
		OldPrice       MONEY NULL,
		NewPrice       MONEY NULL,
		ChangedAt      DATETIME2(3) NOT NULL CONSTRAINT DF_PriceHistory_ChangedAt DEFAULT (SYSDATETIME()),
		ChangedBy      SYSNAME NOT NULL CONSTRAINT DF_PriceHistory_ChangedBy DEFAULT (ORIGINAL_LOGIN())
	);

	CREATE INDEX IX_PriceHistory_ProductID_ChangedAt ON dbo.PriceHistory (ProductID, ChangedAt);
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Product_AdjustPriceByCategory
	@CategoryName  NVARCHAR(15),
	@Percent       DECIMAL(5,2),
	@AdjustedCount INT = NULL OUTPUT
AS
BEGIN
	SET NOCOUNT ON;
	SET XACT_ABORT ON;

	DECLARE @CategoryID INT,
	        @Msg        NVARCHAR(2048);

	SET @AdjustedCount = 0;

	BEGIN TRY
		IF @Percent IS NULL OR @Percent < -50 OR @Percent > 100
			THROW 50001, N'Percentual inválido: informe um valor entre -50 e 100.', 1;

		SELECT @CategoryID = CategoryID
		  FROM dbo.Categories
		 WHERE CategoryName = @CategoryName;

		IF @CategoryID IS NULL
		BEGIN
			SET @Msg = CONCAT(N'Categoria não encontrada: ', ISNULL(@CategoryName, N'(NULL)'), N'.');
			THROW 50002, @Msg, 1;
		END;

		BEGIN TRAN;

		-- O OUTPUT grava o antes (deleted) e o depois (inserted) no mesmo comando
		-- Entao o historico nunca fica dessincronizado do preco, e ChangedAt e ChangedBy vem dos valores default
		UPDATE p
		   SET p.UnitPrice = ROUND(p.UnitPrice * (1 + @Percent / 100), 2)
		OUTPUT deleted.ProductID, deleted.UnitPrice, inserted.UnitPrice
		  INTO dbo.PriceHistory (ProductID, OldPrice, NewPrice)
		  FROM dbo.Products p
		 WHERE p.CategoryID = @CategoryID
		   AND p.UnitPrice IS NOT NULL
		   AND ROUND(p.UnitPrice * (1 + @Percent / 100), 2) <> p.UnitPrice;

		SET @AdjustedCount = @@ROWCOUNT;

		COMMIT;
	END TRY
	BEGIN CATCH
		IF @@TRANCOUNT > 0
			ROLLBACK;

		SET @AdjustedCount = 0;

		EXEC dba.usp_LogError;

		THROW;
	END CATCH;
END;
GO

-- Teste
DECLARE @Qtd INT;

EXEC dbo.usp_Product_AdjustPriceByCategory @CategoryName = N'Beverages', @Percent = 10, @AdjustedCount = @Qtd OUTPUT;

SELECT @Qtd AS ProdutosReajustados;

  SELECT ph.PriceHistoryID, 
         ph.ProductID, 
  	     p.ProductName, 
  	     ph.OldPrice, 
  	     ph.NewPrice, 
  	     ph.ChangedAt, 
  	     ph.ChangedBy
    FROM dbo.PriceHistory ph
    JOIN dbo.Products     p  ON p.ProductID = ph.ProductID
ORDER BY ph.PriceHistoryID;
GO

-- Validacoes com erro 50002 e 50001, respectivamente
EXEC dbo.usp_Product_AdjustPriceByCategory @CategoryName = N'Inexistente', @Percent = 10;
GO

EXEC dbo.usp_Product_AdjustPriceByCategory @CategoryName = N'Beverages',   @Percent = 150;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 05
------------------------------------------------------------------------------------------------------------------------------------------

-- PRIMARY KEY impede o mesmo produto duas vezes no pedido; CHECK impede quantidade zero ou negativa.
-- Um tipo em uso por procedures não pode ser alterado nem excluído, por isso só é criado se não existir.
IF TYPE_ID(N'dbo.OrderItemType') IS NULL
	CREATE TYPE dbo.OrderItemType AS TABLE
	(
		ProductID INT      NOT NULL PRIMARY KEY,
		Quantity  SMALLINT NOT NULL CHECK (Quantity > 0)
	);
GO

CREATE OR ALTER PROCEDURE dbo.usp_Order_Create
	@CustomerID NCHAR(5),
	@EmployeeID INT,
	@Items      dbo.OrderItemType READONLY,
	@OrderID    INT = NULL OUTPUT
AS
BEGIN
	SET NOCOUNT ON;
	SET XACT_ABORT ON;

	DECLARE @Msg       NVARCHAR(MAX),   -- montada sem limite; cortada em 2048 (limite do THROW) só na hora de lançar
	        @ItemCount INT = (SELECT COUNT(*) FROM @Items);

	DECLARE @Reserved TABLE (ProductID INT PRIMARY KEY, UnitPrice MONEY NOT NULL);

	SET @OrderID = NULL;

	BEGIN TRY
		-- Bloco de validacoes iniciais
		IF @ItemCount = 0
			THROW 50011, N'O pedido precisa ter pelo menos um item.', 1;

		IF NOT EXISTS (SELECT 1 FROM dbo.Customers WHERE CustomerID = @CustomerID)
		BEGIN
			SET @Msg = CONCAT(N'Cliente inexistente: ', ISNULL(@CustomerID, N'(NULL)'), N'.');
			THROW 50012, @Msg, 1;
		END;

		IF NOT EXISTS (SELECT 1 FROM dbo.Employees WHERE EmployeeID = @EmployeeID)
		BEGIN
			SET @Msg = CONCAT(N'Funcionário inexistente: ', ISNULL(CAST(@EmployeeID AS NVARCHAR(10)), N'(NULL)'), N'.');
			THROW 50013, @Msg, 1;
		END;

		BEGIN TRAN;

		-- Baixa de estoque condicional. Verificar e baixar no MESMO comando elimina a condicao de corrida do "SELECT para conferir, UPDATE depois"
		-- O OUTPUT captura o preco atual de cada produto, ja com a linha bloqueada por esta transacao
		UPDATE p
		   SET p.UnitsInStock = p.UnitsInStock - i.Quantity
		OUTPUT inserted.ProductID, inserted.UnitPrice
		  INTO @Reserved (ProductID, UnitPrice)
		  FROM dbo.Products p
		  JOIN @Items       i ON i.ProductID = p.ProductID
		 WHERE p.Discontinued = 0
		   AND p.UnitPrice    IS NOT NULL
		   AND p.UnitsInStock >= i.Quantity;

		-- Se algum item ficou de fora, monta a mensagem com todos os itens recusados e aborta tudo
		IF (SELECT COUNT(*) FROM @Reserved) < @ItemCount
		BEGIN
			   SELECT @Msg = CONCAT(N'Pedido não criado. Itens recusados: ', STRING_AGG(CAST(CONCAT(N'produto ', i.ProductID,
			                    CASE WHEN p.ProductID IS NULL THEN N' (inexistente)'
			                         WHEN p.Discontinued = 1  THEN CONCAT(N' (', p.ProductName, N': descontinuado)')
			                         WHEN p.UnitPrice IS NULL THEN CONCAT(N' (', p.ProductName, N': sem preço)')
			                         ELSE CONCAT(N' (', p.ProductName, N': estoque ', ISNULL(p.UnitsInStock, 0), N', pedido ', i.Quantity, N')')
			                          END) AS NVARCHAR(MAX)), N'; ') WITHIN GROUP (ORDER BY i.ProductID), N'.')
			     FROM @Items            i
			LEFT JOIN dbo.Products p ON p.ProductID = i.ProductID
			    WHERE NOT EXISTS (SELECT 1 FROM @Reserved r WHERE r.ProductID = i.ProductID);

			-- Deixa explicito que a lista foi cortada
			IF LEN(@Msg) > 2048
				SET @Msg = LEFT(@Msg, 2044) + N' ...';

			THROW 50010, @Msg, 1;
		END;

		-- Cabecalho do pedido, com o endereço de entrega copiado do cadastro do cliente
		INSERT INTO dbo.Orders (CustomerID, EmployeeID, OrderDate, ShipName, ShipAddress, ShipCity, ShipRegion, ShipPostalCode, ShipCountry)
		SELECT c.CustomerID, 
		       @EmployeeID, 
			   GETDATE(), 
			   c.CompanyName, 
			   c.[Address], 
			   c.City, 
			   c.Region, 
			   c.PostalCode, 
			   c.Country
		  FROM dbo.Customers c
		 WHERE c.CustomerID = @CustomerID;

		-- Pega o ultimo identity atraves do SCOPE_IDENTITY()
		SET @OrderID = CAST(SCOPE_IDENTITY() AS INT);

		-- Adiciona os itens com o preço vigente no momento da baixa
		INSERT INTO dbo.[Order Details] (OrderID, ProductID, UnitPrice, Quantity, Discount)
		SELECT @OrderID, 
		       i.ProductID, 
			   r.UnitPrice, 
			   i.Quantity, 
			   0
		  FROM @Items    i
		  JOIN @Reserved r ON r.ProductID = i.ProductID;

		COMMIT;
	END TRY
	BEGIN CATCH
		IF @@TRANCOUNT > 0
			ROLLBACK;

		-- Nao devolve o ID de um pedido que foi desfeito
		SET @OrderID = NULL;

		EXEC dba.usp_LogError;

		THROW;
	END CATCH;
END;
GO

-- Teste 01: pedido valido
DECLARE @Items   dbo.OrderItemType,
        @OrderID INT;

INSERT INTO @Items (ProductID, Quantity) 
VALUES (1, 2), (2, 1), (3, 1);

SELECT 'Antes' AS Momento, 
       ProductID, 
	   UnitsInStock 
  FROM dbo.Products 
 WHERE ProductID IN (1, 2, 3);

EXEC dbo.usp_Order_Create @CustomerID = N'ALFKI', @EmployeeID = 1, @Items = @Items, @OrderID = @OrderID OUTPUT;

SELECT 'Depois' AS Momento, 
       ProductID, 
	   UnitsInStock 
  FROM dbo.Products 
 WHERE ProductID IN (1, 2, 3);

SELECT OrderID, 
       CustomerID, 
	   EmployeeID, 
	   OrderDate, 
	   ShipName, 
	   ShipCity 
  FROM dbo.Orders 
 WHERE OrderID = @OrderID;

SELECT * FROM dbo.[Order Details] WHERE OrderID = @OrderID;
GO

-- Teste 02: O item 'Gorgonzola Telino' nao tem estoque
DECLARE @Items     dbo.OrderItemType,
        @OrderID   INT,
        @OrdersQty INT = (SELECT COUNT(*) FROM dbo.Orders);

INSERT INTO @Items (ProductID, Quantity) 
VALUES (1, 2), (2, 1), (31, 5);

SELECT 'Antes' AS Momento, 
       ProductID, 
	   UnitsInStock 
  FROM dbo.Products 
 WHERE ProductID IN (1, 2, 31);

BEGIN TRY
	EXEC dbo.usp_Order_Create @CustomerID = N'ALFKI', @EmployeeID = 1, @Items = @Items, @OrderID = @OrderID OUTPUT;
END TRY
BEGIN CATCH
	SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;

-- Aqui e so pra validar que nenhum pedido novo e o estoque dos produtos 1 e 2 seguem intactos
SELECT @OrderID                                       AS OrderID, 
       (SELECT COUNT(*) FROM dbo.Orders) - @OrdersQty AS PedidosNovos;

SELECT 'Depois' AS Momento, 
       ProductID, 
	   UnitsInStock 
  FROM dbo.Products 
 WHERE ProductID IN (1, 2, 31);

GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 06
------------------------------------------------------------------------------------------------------------------------------------------


-- Ponto de atencao:
-- FK_Orders_Customers nao tem ON DELETE CASCADE. Ou seja, um cliente "sem pedidos desde a data X" quase sempre tem pedidos ANTES de X, e o DELETE falha
-- A solucao correta e arquivar o agregado inteiro, filhos antes do pai: [Order Details] -> Orders -> Customers


IF OBJECT_ID(N'dbo.ArchivedCustomers', N'U') IS NULL
	CREATE TABLE dbo.ArchivedCustomers
	(
		CustomerID   NCHAR(5) NOT NULL,
		CompanyName  NVARCHAR(40) NOT NULL,
		ContactName  NVARCHAR(30) NULL,
		ContactTitle NVARCHAR(30) NULL,
		Address      NVARCHAR(60) NULL,
		City         NVARCHAR(15) NULL,
		Region       NVARCHAR(15) NULL,
		PostalCode   NVARCHAR(10) NULL,
		Country      NVARCHAR(15) NULL,
		Phone        NVARCHAR(24) NULL,
		Fax          NVARCHAR(24) NULL,
		ArchivedAt   DATETIME2(3) NOT NULL CONSTRAINT DF_ArchivedCustomers_ArchivedAt DEFAULT (SYSDATETIME()),
		CONSTRAINT PK_ArchivedCustomers PRIMARY KEY CLUSTERED (CustomerID, ArchivedAt)
	);

IF OBJECT_ID(N'dbo.ArchivedOrders', N'U') IS NULL
	CREATE TABLE dbo.ArchivedOrders
	(
		OrderID        INT NOT NULL,
		CustomerID     NCHAR(5) NULL,
		EmployeeID     INT NULL,
		OrderDate      DATETIME NULL,
		RequiredDate   DATETIME NULL,
		ShippedDate    DATETIME NULL,
		ShipVia        INT NULL,
		Freight        MONEY NULL,
		ShipName       NVARCHAR(40) NULL,
		ShipAddress    NVARCHAR(60) NULL,
		ShipCity       NVARCHAR(15) NULL,
		ShipRegion     NVARCHAR(15) NULL,
		ShipPostalCode NVARCHAR(10) NULL,
		ShipCountry    NVARCHAR(15) NULL,
		ArchivedAt     DATETIME2(3) NOT NULL CONSTRAINT DF_ArchivedOrders_ArchivedAt DEFAULT (SYSDATETIME()),
		CONSTRAINT PK_ArchivedOrders PRIMARY KEY CLUSTERED (OrderID)
	);

IF OBJECT_ID(N'dbo.ArchivedOrderDetails', N'U') IS NULL
	CREATE TABLE dbo.ArchivedOrderDetails
	(
		OrderID    INT NOT NULL,
		ProductID  INT NOT NULL,
		UnitPrice  MONEY NOT NULL,
		Quantity   SMALLINT NOT NULL,
		Discount   REAL NOT NULL,
		ArchivedAt DATETIME2(3) NOT NULL CONSTRAINT DF_ArchivedOrderDetails_ArchivedAt DEFAULT (SYSDATETIME()),
		CONSTRAINT PK_ArchivedOrderDetails PRIMARY KEY CLUSTERED (OrderID, ProductID)
	);
GO

CREATE OR ALTER PROCEDURE dbo.usp_Customer_Archive
	@ReferenceDate DATE,
	@ArchivedCount INT = NULL OUTPUT
AS
BEGIN
	SET NOCOUNT ON;
	SET XACT_ABORT ON;

	DECLARE @ArchivedAt DATETIME2(3) = SYSDATETIME();
	DECLARE @Target TABLE (CustomerID NCHAR(5) PRIMARY KEY);

	SET @ArchivedCount = 0;

	BEGIN TRY
		IF @ReferenceDate IS NULL OR @ReferenceDate > CAST(GETDATE() AS DATE)
			THROW 50030, N'Data de referência inválida: informe uma data não nula e não futura.', 1;

		BEGIN TRAN;

		-- Clientes sem nenhum pedido em @ReferenceDate ou depois (inclui quem nunca comprou)
		INSERT INTO @Target (CustomerID)
		SELECT c.CustomerID
		  FROM dbo.Customers c
		 WHERE NOT EXISTS (SELECT 1
		                     FROM dbo.Orders o
		                    WHERE o.CustomerID = c.CustomerID
		                      AND o.OrderDate >= @ReferenceDate);

		DELETE od
		OUTPUT deleted.*, @ArchivedAt
		  INTO dbo.ArchivedOrderDetails (OrderID, ProductID, UnitPrice, Quantity, Discount, ArchivedAt)
		  FROM dbo.[Order Details] od
		  JOIN dbo.Orders          o  ON o.OrderID = od.OrderID
		  JOIN @Target             t  ON t.CustomerID = o.CustomerID
		 WHERE o.OrderDate < @ReferenceDate 
		    OR o.OrderDate IS NULL;

		DELETE o
		OUTPUT deleted.*, @ArchivedAt
		  INTO dbo.ArchivedOrders (OrderID, CustomerID, EmployeeID, OrderDate, RequiredDate, ShippedDate, ShipVia, Freight,
		                           ShipName, ShipAddress, ShipCity, ShipRegion, ShipPostalCode, ShipCountry, ArchivedAt)
		  FROM dbo.Orders o
		  JOIN @Target    t ON t.CustomerID = o.CustomerID
		 WHERE o.OrderDate < @ReferenceDate 
		    OR o.OrderDate IS NULL;

		-- deleted.* com lista de colunas explicita no INTO
		-- Se alguem acrescentar uma coluna em Customers, a procedure passa a falhar, em vez de gravar dados na coluna errada
		DELETE c
		OUTPUT deleted.*, @ArchivedAt
		  INTO dbo.ArchivedCustomers (CustomerID, CompanyName, ContactName, ContactTitle, [Address], City, Region,
		                              PostalCode, Country, Phone, Fax, ArchivedAt)
		  FROM dbo.Customers c
		  JOIN @Target       t ON t.CustomerID = c.CustomerID;

		SET @ArchivedCount = @@ROWCOUNT;

		COMMIT;
	END TRY
	BEGIN CATCH
		IF @@TRANCOUNT > 0
			ROLLBACK;

		SET @ArchivedCount = 0;

		EXEC dba.usp_LogError;

		THROW;
	END CATCH;
END;
GO

-- Teste dentro de uma transacao externa, desfeita no final, para o laboratorio continuar com todos os clientes
-- O commit da procedure apenas diminui o valor em @@TRANCOUNT. Quem confirma ou desfaz e a transação mais externa
DECLARE @Qtd INT;

BEGIN TRAN;
	EXEC dbo.usp_Customer_Archive @ReferenceDate = '19980101', @ArchivedCount = @Qtd OUTPUT;

	SELECT @Qtd AS ClientesArquivados;

	SELECT CustomerID, 
	       CompanyName, 
		   Country, 
		   ArchivedAt 
	  FROM dbo.ArchivedCustomers;

	SELECT (SELECT COUNT(*) FROM dbo.ArchivedOrders)       AS PedidosArquivados,
	       (SELECT COUNT(*) FROM dbo.ArchivedOrderDetails) AS ItensArquivados,
	       (SELECT COUNT(*) FROM dbo.Customers)            AS ClientesRestantes;
ROLLBACK;

SELECT COUNT(*) AS ClientesDepoisDoRollback FROM dbo.Customers;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 07
------------------------------------------------------------------------------------------------------------------------------------------

DROP TABLE IF EXISTS dbo.SupplierStaging;
CREATE TABLE dbo.SupplierStaging
(
	CompanyName NVARCHAR(40) NOT NULL CONSTRAINT PK_SupplierStaging PRIMARY KEY,
	ContactName NVARCHAR(30) NULL,
	City        NVARCHAR(15) NULL,
	Country     NVARCHAR(15) NULL,
	Phone       NVARCHAR(24) NULL
);

-- Os 2 primeiros mudaram o telefone, os dois ultimos sao novos, e o terceiro nao mudou nada...
INSERT INTO dbo.SupplierStaging (CompanyName, ContactName, City, Country, Phone)
VALUES (N'Exotic Liquids', N'Charlotte Cooper', N'London', N'UK', N'(171) 555-9999'),
       (N'Tokyo Traders', N'Yoshi Nagase', N'Tokyo', N'Japan', N'(03) 3555-0000'),
       (N'New Orleans Cajun Delights', N'Shelley Burke', N'New Orleans', N'USA', N'(100) 555-4822'),
       (N'Cerrado Alimentos', N'Dona Maria', N'Goiânia', N'Brazil', N'(62) 3555-1000'),
       (N'Pampa Carnes', N'Seu João', N'Porto Alegre', N'Brazil', N'(51) 3555-2000');

-- A chave de comparacao do merge precisa ser unica no destino
-- O Northwind so tem um indice comum em CompanyName. Sem unicidade, o holdlock nao impede duplicatas e um unico "WHEN MATCHED" 
-- atualizaria todos os fornecedores com o mesmo nome
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dbo.Suppliers') AND name = N'UX_Suppliers_CompanyName')
BEGIN
	CREATE UNIQUE INDEX UX_Suppliers_CompanyName ON dbo.Suppliers (CompanyName);
	DROP INDEX IF EXISTS CompanyName ON dbo.Suppliers;
END;

IF OBJECT_ID(N'dbo.SupplierSyncLog', N'U') IS NULL
	CREATE TABLE dbo.SupplierSyncLog
	(
		SyncLogID   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_SupplierSyncLog PRIMARY KEY CLUSTERED,
		SyncedAt    DATETIME2(3) NOT NULL CONSTRAINT DF_SupplierSyncLog_SyncedAt DEFAULT (SYSDATETIME()),
		[Action]    NVARCHAR(10) NOT NULL,
		SupplierID  INT NULL,
		CompanyName NVARCHAR(40) NULL,
		OldPhone    NVARCHAR(24) NULL,
		NewPhone    NVARCHAR(24) NULL
	);
GO

CREATE OR ALTER PROCEDURE dbo.usp_Supplier_Sync
AS
BEGIN
	SET NOCOUNT ON;
	SET XACT_ABORT ON;

	BEGIN TRY
		BEGIN TRAN;

		MERGE dbo.Suppliers WITH (HOLDLOCK) AS t
		USING dbo.SupplierStaging           AS s
		   ON t.CompanyName = s.CompanyName
		 -- So atualiza o que de fato mudou...
		 WHEN MATCHED AND t.Phone IS DISTINCT FROM s.Phone THEN
		      UPDATE SET t.Phone = s.Phone
		 WHEN NOT MATCHED BY TARGET THEN
		      INSERT (CompanyName, ContactName, City, Country, Phone)
		      VALUES (s.CompanyName, s.ContactName, s.City, s.Country, s.Phone)
		OUTPUT $action, inserted.SupplierID, inserted.CompanyName, deleted.Phone, inserted.Phone
		  INTO dbo.SupplierSyncLog ([Action], SupplierID, CompanyName, OldPhone, NewPhone);

		COMMIT;
	END TRY
	BEGIN CATCH
		IF @@TRANCOUNT > 0
			ROLLBACK;

		EXEC dba.usp_LogError;

		THROW;
	END CATCH;
END;
GO

-- Teste: a primeira execucao insere 2 registros e atualiza outros 2. A segunda nao faz nada...
EXEC dbo.usp_Supplier_Sync;
EXEC dbo.usp_Supplier_Sync;

SELECT * FROM dbo.SupplierSyncLog ORDER BY SyncLogID;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 08
------------------------------------------------------------------------------------------------------------------------------------------

--Cada versao roda dentro de BEGIN TRAN/ROLLBACK, para as tres partirem dos mesmos dados (83 pedidos de clientes do Brasil)
--No SSMS: ligue "Incluir Plano de Execucao Real" (Ctrl + M) e compare a aba Mensagens e a quantidade de planos de cada versao

-- 8.1. Cursor padrao
SET STATISTICS IO, TIME ON;

BEGIN TRAN;

	DECLARE @OrderID08 INT;
	
	DECLARE FreightCursor CURSOR FOR
	 SELECT o.OrderID
	   FROM dbo.Orders    o
	   JOIN dbo.Customers c ON c.CustomerID = o.CustomerID
	  WHERE c.Country = N'Brazil';
	
	OPEN FreightCursor;
	
	-- Tipo de cursor o SQL Server criou de fato (Frescura? Sim! Mas vale apresentar a informacao...)
	SELECT [name], 
	       properties 
	  FROM sys.dm_exec_cursors(@@SPID);
	
	FETCH NEXT FROM FreightCursor INTO @OrderID08;
	
	WHILE @@FETCH_STATUS = 0
	BEGIN
		UPDATE dbo.Orders 
		   SET Freight = Freight * 2 
		 WHERE OrderID = @OrderID08;
	
		FETCH NEXT FROM FreightCursor INTO @OrderID08;
	END;
	
	CLOSE FreightCursor;
	DEALLOCATE FreightCursor;

ROLLBACK;

SET STATISTICS IO, TIME OFF;
GO

-- 8.2. Cursor LOCAL FAST_FORWARD (Somente leitura e somente avanço. LOCAL some sozinho ao fim do lote)
SET STATISTICS IO, TIME ON;

BEGIN TRAN;

	DECLARE @OrderID08 INT;
	
	DECLARE FreightCursor CURSOR LOCAL FAST_FORWARD FOR
	 SELECT o.OrderID
	   FROM dbo.Orders    o
	   JOIN dbo.Customers c ON c.CustomerID = o.CustomerID
	  WHERE c.Country = N'Brazil';
	
	OPEN FreightCursor;
	
	SELECT [name], 
	       properties 
	  FROM sys.dm_exec_cursors(@@SPID);
	
	FETCH NEXT FROM FreightCursor INTO @OrderID08;
	
	WHILE @@FETCH_STATUS = 0
	BEGIN
		UPDATE dbo.Orders 
		   SET Freight = Freight * 2 
		 WHERE OrderID = @OrderID08;
	
		FETCH NEXT FROM FreightCursor INTO @OrderID08;
	END;
	
	CLOSE FreightCursor;
	DEALLOCATE FreightCursor;

ROLLBACK;

SET STATISTICS IO, TIME OFF;
GO

-- 8.3. Set-based: um unico UPDATE com JOIN
SET STATISTICS IO, TIME ON;

BEGIN TRAN;

	UPDATE o
	   SET o.Freight = o.Freight * 2
	  FROM dbo.Orders    o
	  JOIN dbo.Customers c ON c.CustomerID = o.CustomerID
	 WHERE c.Country = N'Brazil';

ROLLBACK;

SET STATISTICS IO, TIME OFF;
GO

--###########################################################################################################################################--
--##                                                                                                                                       ##--
--##  Resultados obtidos (no meu ambiente):                                                                                                ##--
--##                                                                                                                                       ##--
--##  | Versao                    | Planos reais | Leituras logicas | Tempo por execucao | CPU    |                                        ##--
--##  |---------------------------|--------------|------------------|--------------------|--------|                                        ##--
--##  | Cursor padrao             | 167          | 852              | 4,3 ms             | 214 ms |                                        ##--
--##  | Cursor LOCAL FAST_FORWARD | 167          | 354              | 2,7 ms             | 129 ms |                                        ##--
--##  | UPDATE com JOIN           | 1            | 359              | 3,0 ms             | 138 ms |                                        ##--
--##                                                                                                                                       ##--
--##                                                                                                                                       ##--
--##  Leitura dos numeros:                                                                                                                 ##--
--##                                                                                                                                       ##--
--##  - O cursor padrao e Dynamic, Optimistic, Global, respectivamente                                                                     ##--
--##    A cada fetch ele reposiciona e revalida a linha, por isso le cerca de 2,4x mais e gasta cerca de 1,6x mais CPU que o FAST_FORWARD  ##--
--##                                                                                                                                       ##--
--##  - 167 planos = 84 FETCH + 83 UPDATE (pq o ultimo fetch sempre devolve @@FETCH_STATUS = -1)                                           ##--
--##                                                                                                                                       ##--
--##  - O set-based empata com o FAST_FORWARD em leituras: o custo dominante e alterar 83 linhas da PK_Orders, igual nas duas versoes      ##--
--##    A diferença do cursor e linear em numero de linhas: com milhares de linhas, sao milhares de comandos, de entradas de               ##--
--##    log e de idas e vindas, enquanto o UPDATE continua sendo 1 comando                                                                 ##--
--##                                                                                                                                       ##--
--###########################################################################################################################################--

------------------------------------------------------------------------------------------------------------------------------------------
-- 09
------------------------------------------------------------------------------------------------------------------------------------------

-- Medicao entre funcoes escalares e funcao inline
-- O uso de WITH SCHEMABINDING e usada pra garantir a estrutura correta no valor retornado
CREATE OR ALTER FUNCTION dbo.fn_OrderTotal (@OrderID INT)
RETURNS DECIMAL(19,2)
WITH SCHEMABINDING
AS
BEGIN
	RETURN (SELECT CAST(SUM(od.UnitPrice * od.Quantity * (1 - CAST(od.Discount AS DECIMAL(4,2)))) AS DECIMAL(19,2))
	          FROM dbo.[Order Details] od
	         WHERE od.OrderID = @OrderID);
END;
GO

CREATE OR ALTER FUNCTION dbo.itvf_OrderTotal (@OrderID INT)
RETURNS TABLE
WITH SCHEMABINDING
AS
RETURN
	SELECT CAST(SUM(od.UnitPrice * od.Quantity * (1 - CAST(od.Discount AS DECIMAL(4,2)))) AS DECIMAL(19,2)) AS OrderTotal
	  FROM dbo.[Order Details] od
	 WHERE od.OrderID = @OrderID;
GO

-- Teste 01. Funcao escalar vs. inline no SQL Server 2022 (ou 2019)
SET STATISTICS IO, TIME ON;

SELECT o.OrderID, 
       dbo.fn_OrderTotal(o.OrderID) AS OrderTotal
  FROM dbo.Orders o;

     SELECT o.OrderID, 
            t.OrderTotal
       FROM dbo.Orders                     o
CROSS APPLY dbo.itvf_OrderTotal(o.OrderID) t;

SET STATISTICS IO, TIME OFF;
GO

-- Teste 02. Funcao escalar no SQL Server 2017 (pois funcao inline nao existe nesta versao e anteriores...)
ALTER DATABASE CURRENT SET COMPATIBILITY_LEVEL = 140;
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO

SET STATISTICS IO, TIME ON;

SELECT o.OrderID, 
       dbo.fn_OrderTotal(o.OrderID) AS OrderTotal
  FROM dbo.Orders o;

SET STATISTICS IO, TIME OFF;

-- STATISTICS IO nao mostra as leituras feitas dentro de uma funcao escalar. Elas aparecem aqui:
SELECT execution_count, total_logical_reads, total_elapsed_time
  FROM sys.dm_exec_function_stats
 WHERE database_id = DB_ID()
   AND object_id = OBJECT_ID(N'dbo.fn_OrderTotal');
GO

-- 9.3. De volta ao SQL Server 2022, a funcao e reescrita como subconsulta dentro do plano do SELECT
ALTER DATABASE CURRENT SET COMPATIBILITY_LEVEL = 160;
ALTER DATABASE SCOPED CONFIGURATION CLEAR PROCEDURE_CACHE;
GO

SET STATISTICS IO, TIME ON;

SELECT o.OrderID, dbo.fn_OrderTotal(o.OrderID) AS OrderTotal
  FROM dbo.Orders o;

SET STATISTICS IO, TIME OFF;

SELECT execution_count, total_logical_reads, total_elapsed_time
  FROM sys.dm_exec_function_stats
 WHERE database_id = DB_ID()
   AND object_id = OBJECT_ID(N'dbo.fn_OrderTotal');
GO

--#############################################################################################################################################--
--##                                                                                                                                         ##--
--##  Resultado medido (832 pedidos, media de 20 execucoes):                                                                                 ##--
--##  Em uma execucao limpa e em ordem do script, tem-se 831 pedidos. As contagens abaixo variam nessa proporcao:                            ##--
--##                                                                                                                                         ##--
--##  | Versao                | STATISTICS IO                 | Leituras reais | Plano                                          | Tempo   |  ##--
--##  |-----------------------|-------------------------------|----------------|------------------------------------------------|---------|  ##--
--##  | Escalar (Versao 2017) | Orders 4                      | 4 + 1.676      | Compute Scalar chamando a UDF. Serial forçado  | 16,6 ms |  ##--
--##  | Escalar (Versao 2022) | Orders 4; Order Details 1.676 | 1.680          | Nested Loops + Seek + Stream Aggregate         | 5,9 ms  |  ##--
--##  | Inline (Versao 2022)  | Orders 22; Order Details 11   | 33             | Merge Join + Stream Aggregate, 1 scan de cada  | 2,7 ms  |  ##--
--##                                                                                                                                         ##--
--##  O que muda entre versao 2017 e versao 2022:                                                                                            ##--
--##                                                                                                                                         ##--
--##  - Na versao 2017 a funcao escalar roda como objeto separado, uma vez por linha...mas o STATISTICS IO "conta uma lorota"...             ##--
--##    Ele mostra 4 leituras porque nao conta o que acontece dentro: As 1.676 leituras por consulta so aparecem em                          ##--
--##    sys.dm_exec_function_stats. O plano não mostra o custo da funcao, forçando ele em uma leitura serial                                 ##--
--##    (NonParallelPlanReason = TSQLUserDefinedFunctionsNotParallelizable)                                                                  ##--
--##                                                                                                                                         ##--
--##  - Na versao 2022 entra a funcao escalar inlining: se a funcao e elegível (is_inlineable = 1), o corpo dela vira uma                    ##--
--##    uma subconsulta correlacionada dentro do plano do SELECT. O custo fica visível, o otimizador pode paralelizar                        ##--
--##    e o tempo caiu de 16,6 para 5,9 ms, sem mudar uma linha de codigo                                                                    ##--
--##  - Mesmo inlined, a funcao escalar não chega perto da inline: a subconsulta escalar com SUM virou Nested Loops com 832 buscas,          ##--
--##    enquanto a inline foi descorrelacionada num unico join. Funcao inline (RETURNS TABLE) continua sendo a escolha certa                 ##--
--##                                                                                                                                         ##--
--##  - Inlining tem lista de restricoes (sem GETDATE() e outras funcoes dependentes de tempo, sem WHILE, sem variavel de tabela, etc...     ##--
--##    (Vale conferir usando is_inlineable em sys.sql_modules)                                                                              ##--
--##    Ele pode ser desligado (WITH INLINE = OFF), por consulta (Usando o HINT('DISABLE_TSQL_SCALAR_UDF_INLINING'))                         ##--
--##    ou por banco (ALTER DATABASE SCOPED CONFIGURATION SET TSQL_SCALAR_UDF_INLINING = OFF)                                                ##--
--##                                                                                                                                         ##--
--#############################################################################################################################################--

------------------------------------------------------------------------------------------------------------------------------------------
-- 10
------------------------------------------------------------------------------------------------------------------------------------------

-- Tentativas que falham, para reproduzir os erros 1939, 4512 e 10126 (rodar e ler a aba "Mensagens")
CREATE OR ALTER VIEW dbo.vw_SalesByEmployeeMonth
AS
  SELECT o.EmployeeID, 
         YEAR(o.OrderDate)                                   AS OrderYear, 
  	     MONTH(o.OrderDate)                                  AS OrderMonth,
         COUNT(DISTINCT o.OrderID)                           AS OrderCount,
         SUM(od.UnitPrice * od.Quantity * (1 - od.Discount)) AS TotalSold
    FROM dbo.Orders          o
    JOIN dbo.[Order Details] od ON od.OrderID = o.OrderID
GROUP BY o.EmployeeID, YEAR(o.OrderDate), MONTH(o.OrderDate);
GO

-- Cenario de erro 1939
CREATE UNIQUE CLUSTERED INDEX CIX_vw_SalesByEmployeeMonth ON dbo.vw_SalesByEmployeeMonth (EmployeeID, OrderYear, OrderMonth);
GO

-- Cenario de erro 4512
CREATE OR ALTER VIEW dbo.vw_SalesByEmployeeMonth
WITH SCHEMABINDING
AS
  SELECT o.EmployeeID, 
         YEAR(o.OrderDate)  AS OrderYear, 
		 MONTH(o.OrderDate) AS OrderMonth,
         COUNT_BIG(*)       AS LineCount
    FROM Orders o
GROUP BY o.EmployeeID, YEAR(o.OrderDate), MONTH(o.OrderDate);
GO

CREATE OR ALTER VIEW dbo.vw_SalesByEmployeeMonth
WITH SCHEMABINDING
AS
  SELECT o.EmployeeID, 
         YEAR(o.OrderDate)             AS OrderYear, 
		 MONTH(o.OrderDate)            AS OrderMonth,
         COUNT_BIG(*)                  AS LineCount,
         COUNT_BIG(DISTINCT o.OrderID) AS OrderCount
    FROM dbo.Orders          o
    JOIN dbo.[Order Details] od ON od.OrderID = o.OrderID
GROUP BY o.EmployeeID, YEAR(o.OrderDate), MONTH(o.OrderDate);
GO

-- Cenario de erro 10126
CREATE UNIQUE CLUSTERED INDEX CIX_vw_SalesByEmployeeMonth ON dbo.vw_SalesByEmployeeMonth (EmployeeID, OrderYear, OrderMonth);
GO

-- Versao final. As opções SET abaixo sao as exigidas para criar e manter views indexadas (que e o padrao do SSMS)
SET ANSI_NULLS, ANSI_PADDING, ANSI_WARNINGS, ARITHABORT, CONCAT_NULL_YIELDS_NULL, QUOTED_IDENTIFIER ON;
SET NUMERIC_ROUNDABORT OFF;
GO

CREATE OR ALTER VIEW dbo.vw_SalesByEmployeeMonth_Totals
WITH SCHEMABINDING
AS
  SELECT o.EmployeeID,
         YEAR(o.OrderDate)                                                         AS OrderYear,
         MONTH(o.OrderDate)                                                        AS OrderMonth,
         COUNT_BIG(*)                                                              AS LineCount,
         SUM(od.UnitPrice * od.Quantity * (1 - CAST(od.Discount AS DECIMAL(4,2)))) AS TotalSold
    FROM dbo.Orders          o
    JOIN dbo.[Order Details] od ON od.OrderID = o.OrderID
GROUP BY o.EmployeeID, YEAR(o.OrderDate), MONTH(o.OrderDate);
GO

CREATE UNIQUE CLUSTERED INDEX CIX_vw_SalesByEmployeeMonth_Totals ON dbo.vw_SalesByEmployeeMonth_Totals (EmployeeID, OrderYear, OrderMonth);
GO

-- Quantidade de pedidos:
CREATE OR ALTER VIEW dbo.vw_SalesByEmployeeMonth_Orders
WITH SCHEMABINDING
AS
  SELECT o.EmployeeID,
         YEAR(o.OrderDate)  AS OrderYear,
         MONTH(o.OrderDate) AS OrderMonth,
         COUNT_BIG(*)       AS OrderCount
    FROM dbo.Orders o
GROUP BY o.EmployeeID, YEAR(o.OrderDate), MONTH(o.OrderDate);
GO

CREATE UNIQUE CLUSTERED INDEX CIX_vw_SalesByEmployeeMonth_Orders ON dbo.vw_SalesByEmployeeMonth_Orders (EmployeeID, OrderYear, OrderMonth);
GO

-- A view pedida no enunciado comum (sem indice), lendo os dois índices acima. O hint NOEXPAND le o indice da view em vez de expandir a definicao
-- Colocado dentro da definicao, o hint vale para qualquer consulta na view, sem depender de quem a consulta lembrar dele
CREATE OR ALTER VIEW dbo.vw_SalesByEmployeeMonth
AS
SELECT t.EmployeeID,
       e.FirstName + N' ' + e.LastName    AS Employee,
       t.OrderYear,
       t.OrderMonth,
       o.OrderCount,
       CAST(t.TotalSold AS DECIMAL(19,2)) AS TotalSold
  FROM dbo.vw_SalesByEmployeeMonth_Totals t WITH (NOEXPAND)
  JOIN dbo.vw_SalesByEmployeeMonth_Orders o WITH (NOEXPAND) ON  o.EmployeeID = t.EmployeeID
                                                            AND o.OrderYear  = t.OrderYear
                                                            AND o.OrderMonth = t.OrderMonth
  JOIN dbo.Employees                      e                 ON  e.EmployeeID = t.EmployeeID;
GO

-- Pedidos sem nenhum item somem do resultado
SELECT COUNT(*) AS PedidosSemItens
  FROM dbo.Orders o
 WHERE NOT EXISTS (SELECT 1 
                     FROM dbo.[Order Details] od 
					WHERE od.OrderID = o.OrderID);

-- So as duas views indexadas e Employees aparecem: Orders e [Order Details] nao sao lidas
SET STATISTICS IO ON;

  SELECT EmployeeID, 
         Employee, 
		 OrderYear, 
		 OrderMonth, 
		 OrderCount, 
		 TotalSold
    FROM dbo.vw_SalesByEmployeeMonth
ORDER BY EmployeeID, OrderYear, OrderMonth;

SET STATISTICS IO OFF;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 11
------------------------------------------------------------------------------------------------------------------------------------------

CREATE OR ALTER TRIGGER dbo.trg_Products_PriceAudit
ON dbo.Products
AFTER UPDATE
AS
BEGIN
	SET NOCOUNT ON;

	-- UPDATE(UnitPrice) so diz que a coluna estava no SET, nao que o valor mudou. Serve como saida rapida
	IF NOT UPDATE(UnitPrice) OR NOT EXISTS (SELECT 1 FROM inserted)
		RETURN;

	-- Multi-linha: inserted e deleted são tabelas com TODAS as linhas do comando
	INSERT INTO dbo.PriceHistory (ProductID, OldPrice, NewPrice)
	SELECT i.ProductID, 
	       d.UnitPrice, 
		   i.UnitPrice
	  FROM inserted i
	  JOIN deleted  d ON d.ProductID = i.ProductID
	 WHERE i.UnitPrice IS DISTINCT FROM d.UnitPrice;
END;
GO

-- Teste: 10 produtos de uma vez = 10 linhas de historico
DECLARE @Antes INT = (SELECT COUNT(*) FROM dbo.PriceHistory);

UPDATE dbo.Products 
   SET UnitPrice = UnitPrice + 1 
 WHERE ProductID BETWEEN 1 AND 10;

SELECT COUNT(*) - @Antes AS LinhasNovas_Alteracao
  FROM dbo.PriceHistory;

-- Preco no SET, mas sem mudar o valor: nenhuma linha
SET @Antes = (SELECT COUNT(*) FROM dbo.PriceHistory);

UPDATE dbo.Products 
   SET UnitPrice = UnitPrice 
 WHERE ProductID BETWEEN 1 AND 10;

SELECT COUNT(*) - @Antes AS LinhasNovas_MesmoValor
  FROM dbo.PriceHistory;

-- Se for outra coluna, naturalmente nao retorna nenhuma linha
SET @Antes = (SELECT COUNT(*) FROM dbo.PriceHistory);

UPDATE dbo.Products 
   SET ReorderLevel = ReorderLevel 
 WHERE ProductID BETWEEN 1 AND 10;

SELECT COUNT(*) - @Antes AS LinhasNovas_OutraColuna
  FROM dbo.PriceHistory;
GO

-- A procedure do exercicio 4 agora duplica o histórico...mas porque duplica?
-- O UPDATE da procedure grava o histórico pelo OUTPUT ... INTO e, ao terminar, dispara o trigger AFTER UPDATE
-- gravando as mesmas mudanças de novo. Ou seja: duas fontes registrando o mesmo evento
DECLARE @Antes INT = (SELECT MAX(PriceHistoryID) FROM dbo.PriceHistory),
        @Qtd   INT;

EXEC dbo.usp_Product_AdjustPriceByCategory @CategoryName = N'Condiments', @Percent = 5, @AdjustedCount = @Qtd OUTPUT;

SELECT @Qtd     AS ProdutosReajustados, 
       COUNT(*) AS LinhasDeHistorico
  FROM dbo.PriceHistory
 WHERE PriceHistoryID > @Antes;

  SELECT ProductID, 
         OldPrice, 
		 NewPrice, 
		 COUNT(*)   AS Vezes
    FROM dbo.PriceHistory
   WHERE PriceHistoryID > @Antes
GROUP BY ProductID, OldPrice, NewPrice
  HAVING COUNT(*) > 1;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Product_AdjustPriceByCategory
	@CategoryName  NVARCHAR(15),
	@Percent       DECIMAL(5,2),
	@AdjustedCount INT = NULL OUTPUT
AS
BEGIN
	SET NOCOUNT ON;
	SET XACT_ABORT ON;

	DECLARE @CategoryID INT,
	        @Msg        NVARCHAR(2048);

	SET @AdjustedCount = 0;

	BEGIN TRY
		-- Mera validacao inicial
		IF @Percent IS NULL OR @Percent < -50 OR @Percent > 100
			THROW 50001, N'Percentual inválido: informe um valor entre -50 e 100.', 1;

		SELECT @CategoryID = CategoryID
		  FROM dbo.Categories
		 WHERE CategoryName = @CategoryName;

		IF @CategoryID IS NULL
		BEGIN
			SET @Msg = CONCAT(N'Categoria não encontrada: ', ISNULL(@CategoryName, N'(NULL)'), N'.');
			THROW 50002, @Msg, 1;
		END;

		BEGIN TRAN;

		-- O historico agora e responsabilidade exclusiva do trg_Products_PriceAudit
		UPDATE p
		   SET p.UnitPrice = ROUND(p.UnitPrice * (1 + @Percent / 100), 2)
		  FROM dbo.Products p
		 WHERE p.CategoryID = @CategoryID
		   AND p.UnitPrice IS NOT NULL
		   AND ROUND(p.UnitPrice * (1 + @Percent / 100), 2) <> p.UnitPrice;

		-- O trigger nao altera o @@ROWCOUNT do chamador
		SET @AdjustedCount = @@ROWCOUNT;		

		COMMIT;
	END TRY
	BEGIN CATCH
		IF @@TRANCOUNT > 0
			ROLLBACK;

		SET @AdjustedCount = 0;

		EXEC dba.usp_LogError;

		THROW;
	END CATCH;
END;
GO

-- Testes:
DECLARE @Antes INT = (SELECT MAX(PriceHistoryID) FROM dbo.PriceHistory),
        @Qtd   INT;

EXEC dbo.usp_Product_AdjustPriceByCategory @CategoryName = N'Condiments', @Percent = 5, @AdjustedCount = @Qtd OUTPUT;

SELECT @Qtd     AS ProdutosReajustados, 
       COUNT(*) AS LinhasDeHistorico
  FROM dbo.PriceHistory
 WHERE PriceHistoryID > @Antes;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 12
------------------------------------------------------------------------------------------------------------------------------------------

IF USER_ID(N'AppUser') IS NULL
	CREATE USER AppUser WITHOUT LOGIN;

GRANT EXECUTE ON OBJECT::dbo.usp_Order_Create TO AppUser;
GO

-- Primeira tentativa: So com EXECUTE na procedure, ele Falha antes de chegar nela
-- declarar uma variavel de um tipo de tabela exige permissão EXECUTE no proprio tipo
EXECUTE AS USER = N'AppUser';
BEGIN TRY
	EXEC (N'DECLARE @Items dbo.OrderItemType;');
END TRY
BEGIN CATCH
	SELECT N'Sem permissão no tipo' AS Teste, ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;
-- Aqui usa-se um REVERT sempre fora do TRY, pois um um erro nao pode deixar a sessao personificada
REVERT;
GO

GRANT EXECUTE ON TYPE::dbo.OrderItemType TO AppUser;
GO

EXECUTE AS USER = N'AppUser';

SELECT USER_NAME() AS UsuarioAtual, ORIGINAL_LOGIN() AS LoginOriginal;

-- Criar o pedido pela procedure funciona, porque procedure e tabelas tem o mesmo dono/owner (dbo)
-- Na cadeia de propriedade, o SQL Server confere a permissao do chamador no primeiro objeto (EXECUTE na procedure) e pula a checagem nas tabelas
DECLARE @Items   dbo.OrderItemType,
        @OrderID INT;

INSERT INTO @Items (ProductID, Quantity) 
     VALUES (4, 1), (6, 2);

BEGIN TRY
	EXEC dbo.usp_Order_Create @CustomerID = N'BONAP', @EmployeeID = 2, @Items = @Items, @OrderID = @OrderID OUTPUT;
	SELECT N'Pedido criado pela procedure' AS Teste, @OrderID AS OrderID;
END TRY
BEGIN CATCH
	SELECT N'Pedido pela procedure' AS Teste, ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;

-- Em um SELECT direto nao existe cadeia. Logo, a permissao e checada em Orders, e o AppUser nao tem SELECT
BEGIN TRY
	SELECT TOP 1 
	       OrderID, 
		   CustomerID
	  FROM dbo.Orders;
END TRY
BEGIN CATCH
	SELECT N'SELECT direto em Orders' AS Teste, ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;

REVERT;
GO

-- Mesma consulta, estatica e dinamica
CREATE OR ALTER PROCEDURE dbo.usp_Order_Get
	@OrderID INT
AS
BEGIN
	SET NOCOUNT ON;

	SELECT OrderID, CustomerID, OrderDate
	  FROM dbo.Orders
	 WHERE OrderID = @OrderID;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Order_GetDynamic
	@OrderID INT
AS
BEGIN
	SET NOCOUNT ON;

	EXEC sys.sp_executesql
		N'SELECT OrderID, CustomerID, OrderDate FROM dbo.Orders WHERE OrderID = @OrderID;',
		N'@OrderID INT',
		@OrderID = @OrderID;
END;
GO

GRANT EXECUTE ON OBJECT::dbo.usp_Order_Get        TO AppUser;
GRANT EXECUTE ON OBJECT::dbo.usp_Order_GetDynamic TO AppUser;
GO

EXECUTE AS USER = N'AppUser';

BEGIN TRY
	-- Funciona por conta da cadeia de propriedade
	EXEC dbo.usp_Order_Get @OrderID = 10248;
END TRY
BEGIN CATCH
	SELECT N'Estática' AS Teste, ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;

BEGIN TRY
	-- Falha, com erro 229 em Orders
	EXEC dbo.usp_Order_GetDynamic @OrderID = 10248;
END TRY
BEGIN CATCH
	SELECT N'Dinâmica' AS Teste, ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;

REVERT;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 13
------------------------------------------------------------------------------------------------------------------------------------------


-- Na janela 1 abre a transacao e segura um lock exclusivo na linha do produto 1
-- (PELO AMOR DE DEUS, aqui nao se faz o commit...)
USE NorthwindLab;
SELECT @@SPID AS SessaoBloqueadora;
BEGIN TRAN;
UPDATE dbo.Products
   SET UnitsInStock = UnitsInStock + 100 
 WHERE ProductID = 1;

-- Na janela 2 precisa de um lock compartilhado na mesma linha, e ele fica esperando (LCK_M_S)
USE NorthwindLab;
SELECT *
  FROM dbo.Products;

-- Na janela 3 se tem o diagnostico. Quem espera, por que espera, e atras de quem ele fica esperando...
     SELECT r.session_id,
            r.blocking_session_id,
            r.[status],
            r.wait_type,
            r.wait_time AS wait_time_ms,
            r.wait_resource,
            t.[text]    AS sql_text
       FROM sys.dm_exec_requests               r
CROSS APPLY sys.dm_exec_sql_text(r.sql_handle) t
      WHERE r.blocking_session_id <> 0;

-- Na query abaixo, o bloqueador esta ocioso com transacao aberta, por isso NÃO aparece em sys.dm_exec_requests
-- So se acha pela view sys.dm_exec_sessions, e o ultimo comando dele vem da coluna most_recent_sql_handle
     SELECT s.session_id,
            s.[status],
            s.login_name,
            s.host_name,
            s.program_name,
            s.open_transaction_count,
            s.last_request_end_time,
            t.[text] AS last_sql_text
       FROM sys.dm_exec_sessions    s
       JOIN sys.dm_exec_connections c ON c.session_id = s.session_id
CROSS APPLY sys.dm_exec_sql_text(c.most_recent_sql_handle) t
      WHERE s.session_id IN (SELECT blocking_session_id 
	                           FROM sys.dm_exec_requests 
							  WHERE blocking_session_id <> 0)
        AND s.session_id NOT IN (SELECT session_id 
		                           FROM sys.dm_exec_requests 
								  WHERE blocking_session_id <> 0);

-- Os locks: GRANT do bloqueador e WAIT do bloqueado, no mesmo recurso (KEY da PK_Products)
SELECT tl.request_session_id,
       tl.resource_type,
       tl.resource_description,
       tl.request_mode,
       tl.request_status,
       CASE WHEN tl.resource_type = N'OBJECT' THEN OBJECT_NAME(tl.resource_associated_entity_id)
            ELSE OBJECT_NAME(p.object_id) 
			 END AS object_name,
       i.[name]  AS index_name
     FROM sys.dm_tran_locks tl
LEFT JOIN sys.partitions    p  ON p.hobt_id = tl.resource_associated_entity_id
LEFT JOIN sys.indexes       i  ON i.object_id = p.object_id AND i.index_id   = p.index_id
    WHERE tl.resource_database_id = DB_ID()
      AND tl.resource_type <> N'DATABASE'
 ORDER BY tl.request_session_id, tl.resource_type;
GO

--###########################################################################################################################--
--##                                                                                                                       ##--
--##  Na janela 1, o commit e feito:                                                                                       ##--
--##  - O UPDATE e confirmado, o lock e liberado, a janela 2 continua na hora e ja enxerga UnitsInStock + 100              ##--
--##                                                                                                                       ##--
--##  Na janela 3, ocorre um KILL <SessaoBloqueadora>, e depois KILL <SessaoBloqueadora> WITH STATUSONLY:                  ##--
--##  - A sessao e encerrada e a transacao dela e desfeita, pois o UPDATE some. A janela 2 continua e ve o valor original  ##--
--##  - O rollback de um KILL leva tempo proporcional ao trabalho a desfazer. O WITH STATUSONLY mostra o progresso         ##--
--##  - E sempre bom lembrar que o KILL e o ultimo recurso!!!                                                              ##--
--##                                                                                                                       ##--
--###########################################################################################################################--

------------------------------------------------------------------------------------------------------------------------------------------
-- 14
------------------------------------------------------------------------------------------------------------------------------------------

-- Provocando o deadlock em duas janelas:

-- Janela 1, para a tabela Products:
USE NorthwindLab;
BEGIN TRAN;
UPDATE dbo.Products
   SET UnitsOnOrder = UnitsOnOrder + 1 
 WHERE ProductID = 1;

-- JANELA 2
USE NorthwindLab;
BEGIN TRAN;

-- passo 2: Lock em Orders (10248)
UPDATE dbo.Orders
   SET Freight = Freight + 1 
 WHERE OrderID = 10248;

-- Etapa 3 (depois do etapa 2 da Janela 2):
UPDATE dbo.Orders
   SET Freight = Freight + 1 
 WHERE OrderID = 10248;
COMMIT;

-- Etapa 4: espera a Janela 1 -> ciclo
UPDATE dbo.Products
   SET UnitsOnOrder = UnitsOnOrder + 1 
 WHERE ProductID = 1;
COMMIT;

-- Grafo do deadlock na sessao system_health
-- O event_file tem MAX_DISPATCH_LATENCY de 120 s: o grafo pode levar ate 2 minutos para aparecer no arquivo
     SELECT x.event_xml.[value]('(event/@timestamp)[1]', 'DATETIME2(3)')            AS EventTimeUtc,
            x.event_xml.query('(event/data[@name="xml_report"]/value/deadlock)[1]') AS DeadlockGraph
       FROM sys.fn_xe_file_target_read_file(N'system_health*.xel', NULL, NULL, NULL) f
CROSS APPLY (SELECT CAST(f.event_data AS XML)) x(event_xml)
      WHERE f.object_name = N'xml_deadlock_report'
   ORDER BY EventTimeUtc DESC;

-- O alvo em memoria mostra o deadlock na hora, mas guarda pouco historico e some no reinicio do processo...
     SELECT x.ev.[value]('@timestamp', 'DATETIME2(3)')                 AS EventTimeUtc,
            x.ev.query('(data[@name="xml_report"]/value/deadlock)[1]') AS DeadlockGraph
       FROM (SELECT CAST(t.target_data AS XML) AS target_xml
               FROM sys.dm_xe_session_targets t
               JOIN sys.dm_xe_sessions        s ON s.address = t.event_session_address
              WHERE s.[name] = N'system_health'
                AND t.target_name = N'ring_buffer') rb
CROSS APPLY rb.target_xml.nodes('RingBufferTarget/event[@name="xml_deadlock_report"]') x(ev)
   ORDER BY EventTimeUtc DESC;

-- Leitura do grafo em tabela: quem é dono de qual lock e quem espera por ele. O ciclo fica evidente:
-- o processo A é dono de X em PK_Products e espera X em PK_Orders; o B, o contrário.
     SELECT x.event_xml.value('(event/@timestamp)[1]', 'DATETIME2(3)')                                       AS EventTimeUtc,
            r.n.value('@objectname', 'NVARCHAR(256)')                                                        AS ObjectName,
            r.n.value('@indexname', 'NVARCHAR(256)')                                                         AS IndexName,
            r.n.value('(owner-list/owner/@id)[1]', 'VARCHAR(50)')                                            AS OwnerProcess,
            r.n.value('(owner-list/owner/@mode)[1]', 'VARCHAR(10)')                                          AS OwnerMode,
            r.n.value('(waiter-list/waiter/@id)[1]', 'VARCHAR(50)')                                          AS WaiterProcess,
            r.n.value('(waiter-list/waiter/@mode)[1]', 'VARCHAR(10)')                                        AS WaiterMode,
            x.event_xml.value('(event/data/value/deadlock/victim-list/victimProcess/@id)[1]', 'VARCHAR(50)') AS VictimProcess
       FROM sys.fn_xe_file_target_read_file(N'system_health*.xel', NULL, NULL, NULL) f
CROSS APPLY (SELECT CAST(f.event_data AS XML))                                       x(event_xml)
CROSS APPLY x.event_xml.nodes('event/data/value/deadlock/resource-list/*')           r(n)
      WHERE f.object_name = N'xml_deadlock_report'
   ORDER BY EventTimeUtc DESC;
GO

-- Procedure com retry: Repete a transacao inteira so quando ERROR_NUMBER() = 1205, ate 3 tentativas
-- @Order e @Delay existem apenas para reproduzir o deadlock neste laboratorio
CREATE OR ALTER PROCEDURE dbo.usp_ProductOrder_Touch
	-- 'PO' = Primeiro a tabela Products, e depois a tabela Orders; 'OP' = ordem inversa
	@Order       CHAR(2)  = 'PO',
	-- Pausa entre os dois UPDATE's
	@Delay       CHAR(8)  = '00:00:00',
	@MaxAttempts TINYINT  = 3
AS
BEGIN
	SET NOCOUNT ON;
	SET XACT_ABORT ON;

	DECLARE @Attempt  TINYINT = 1,
	        @ErrorNum INT,
	        @Backoff  DATETIME;

	-- Aqui o Retry so faz sentido se esta procedure e dona da transacao
	IF @@TRANCOUNT > 0
		THROW 50040, N'dbo.usp_ProductOrder_Touch não pode ser chamada dentro de uma transação aberta.', 1;

	IF @Order NOT IN ('PO', 'OP')
		THROW 50041, N'@Order deve ser ''PO'' ou ''OP''.', 1;

	WHILE 1 = 1
	BEGIN
		BEGIN TRY
			BEGIN TRAN;

			IF @Order = 'PO'
			BEGIN
				UPDATE dbo.Products
				   SET UnitsOnOrder = UnitsOnOrder + 1 
				 WHERE ProductID = 1;
				
				WAITFOR DELAY @Delay;
				
				UPDATE dbo.Orders
				   SET Freight = Freight + 1
				 WHERE OrderID = 10248;
			END
			ELSE
			BEGIN
				UPDATE dbo.Orders
				   SET Freight = Freight + 1
				 WHERE OrderID   = 10248;
				
				WAITFOR DELAY @Delay;
				
				UPDATE dbo.Products
				   SET UnitsOnOrder = UnitsOnOrder + 1
				 WHERE ProductID = 1;
			END;

			COMMIT;

			PRINT CONCAT(N'Concluída na tentativa ', @Attempt, N'.');
			RETURN 0;
		END TRY
		BEGIN CATCH
			SET @ErrorNum = ERROR_NUMBER();

			IF @@TRANCOUNT > 0
				ROLLBACK;

			-- Cada deadlock fica registrado, mesmo os que o retry resolve
			EXEC dba.usp_LogError;

			IF @ErrorNum = 1205 AND @Attempt < @MaxAttempts
			BEGIN
				-- Espera curta e crescente, para as duas sessoes nao coincidirem (de novo) no mesmo instante
				SET @Backoff = DATEADD(MILLISECOND, 100 * @Attempt + ABS(CHECKSUM(NEWID())) % 100, CAST('00:00:00' AS DATETIME));
				PRINT CONCAT(N'Deadlock na tentativa ', @Attempt, N'. Repetindo...');
				
				SET @Attempt += 1;
				
				WAITFOR DELAY @Backoff;
				CONTINUE;
			END;

			-- No caso de haver outro erro, ou tentativas esgotadas, devolve ao chamador
			THROW;
		END CATCH;
	END;
END;
GO

--#########################################################################################################################################--
--##                                                                                                                                     ##--
--## Em ate ~5 segundos, o monitor de deadlock encontra o ciclo, escolhe a transacao mais barata de desfazer,                            ##--
--## desfaz a transacao dela e devolve o erro 1205, enquanto a outra janela segue normalmente...                                         ##--
--##                                                                                                                                     ##--
--## Na query onde gera o problema, o erro 1205 aborta o lote e desfaz a transacao inteira, com ou sem XACT_ABORT                        ##--
--## o commit seguinte falha com o erro 3902 e SELECT @@TRANCOUNT devolve 0. Todo o trabalho da transacao precisa ser refeito do início  ##--
--##                                                                                                                                     ##--
--#########################################################################################################################################--
