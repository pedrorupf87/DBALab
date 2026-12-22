
USE [master]
GO

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  Cenario 01 - Inventario da instancia:                                                                                                               ##--
--##                                                                                                                                                      ##--
--##  - O script eh somente leitura: ele cria apenas tabelas temporarias e nao altera nenhuma configuracao. Pode ser rodado inteiro, de uma vez           ##--
--##                                                                                                                                                      ##--
--##  - Nenhum nome de servidor ou de instancia esta fixo no codigo, entao ele pode ser reaproveitado em outras instancias                                ##--
--##                                                                                                                                                      ##--
--##  - Eh preciso ter VIEW SERVER STATE e permissao para ler o ERRORLOG. No laboratorio, o mais simples eh usar um login sysadmin                        ##--
--##                                                                                                                                                      ##--
--##  - A tarefa 04 roda no PowerShell, fora do SSMS, e por isso esta comentada                                                                           ##--
--##                                                                                                                                                      ##--
--##  - Na tarefa 05, confira a CU mais recente no site da Microsoft e atualize a @UltimaCU antes de rodar                                                ##--
--##                                                                                                                                                      ##--
--##  - Os resultados coletados estao na ficha Runbooks\inventario-MSSQLSERVER.md                                                                         ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--

-- Evita que o SQL Server envie mensagens informando quantas linhas foram afetadas por cada instrucao SQL
SET NOCOUNT ON;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 01 (Inventario da instancia)
------------------------------------------------------------------------------------------------------------------------------------------

-- 01.1 - Ficha da instancia
-- As configuracoes de rede ficam no registro, e os textos vem com um NCHAR(0) no final. Sem o REPLACE, o TRY_CAST da porta devolve NULL
DROP TABLE IF EXISTS #Rede;

SELECT registry_key                                                                          AS Chave,
       value_name                                                                            AS Nome,
       REPLACE(CAST(value_data AS NVARCHAR(256)) COLLATE Latin1_General_BIN2, NCHAR(0), N'') AS Valor
  INTO #Rede
  FROM sys.dm_server_registry
 WHERE registry_key LIKE N'%\SuperSocketNetLib\%';

DECLARE @TcpHabilitado NVARCHAR(3),
        @PortaDAC      INT,
        @PortaTCP      NVARCHAR(256);

SELECT @TcpHabilitado = CASE WHEN Valor = N'1' THEN N'Sim' ELSE N'Nao' END
  FROM #Rede
 WHERE Chave LIKE N'%\SuperSocketNetLib\Tcp'
   AND Nome = N'Enabled';

SELECT @PortaDAC = TRY_CAST(Valor AS INT)
  FROM #Rede
 WHERE Chave LIKE N'%\AdminConnection\Tcp'
   AND Nome = N'TcpDynamicPorts';

-- A porta do DAC (conexao dedicada de administrador) tambem aparece aqui como TSQL. Sem separar as duas, e facil anotar a porta errada
SELECT @PortaTCP = STRING_AGG(CAST(p.[port] AS NVARCHAR(10)), N', ')
  FROM (SELECT DISTINCT [port]
          FROM sys.dm_tcp_listener_states
         WHERE [type_desc] = N'TSQL'
           AND [port] <> ISNULL(@PortaDAC, 1434)) p;

-- Uma linha por item, para facilitar a copia para a ficha. O CAST e necessario porque SERVERPROPERTY devolve sql_variant
     SELECT f.Grupo,
            f.Item,
            f.Valor
       FROM sys.dm_os_sys_info i
CROSS APPLY (VALUES ( 1, N'Identificacao', N'Servidor',                            CAST(SERVERPROPERTY('MachineName') AS NVARCHAR(256))),
                    ( 2, N'Identificacao', N'Instancia',                           CAST(ISNULL(SERVERPROPERTY('InstanceName'), N'MSSQLSERVER') AS NVARCHAR(256))),
                    ( 3, N'Versao',        N'Produto',                             CAST(LEFT(@@VERSION, CHARINDEX(N' - ', @@VERSION) - 1) AS NVARCHAR(256))),
                    ( 4, N'Versao',        N'Build',                               CAST(SERVERPROPERTY('ProductVersion') AS NVARCHAR(256))),
                    ( 5, N'Versao',        N'Edicao',                              CAST(SERVERPROPERTY('Edition') AS NVARCHAR(256))),
                    ( 6, N'Versao',        N'Nivel do produto',                    CAST(SERVERPROPERTY('ProductLevel') AS NVARCHAR(256))),
                    ( 7, N'Versao',        N'CU',                                  CAST(ISNULL(SERVERPROPERTY('ProductUpdateLevel'), N'Nenhuma') AS NVARCHAR(256))),
                    ( 8, N'Versao',        N'KB da ultima atualizacao',            CAST(ISNULL(SERVERPROPERTY('ProductUpdateReference'), N'Nenhum') AS NVARCHAR(256))),
                    ( 9, N'Collation',     N'Collation do servidor',               CAST(SERVERPROPERTY('Collation') AS NVARCHAR(256))),
                    (10, N'Hardware',      N'Nucleos fisicos',                     CAST(i.socket_count * i.cores_per_socket AS NVARCHAR(256))),
                    (11, N'Hardware',      N'Nucleos logicos',                     CAST(i.cpu_count AS NVARCHAR(256))),
                    (12, N'Hardware',      N'Memoria fisica (MB)',                 CAST(i.physical_memory_kb / 1024 AS NVARCHAR(256))),
                    (13, N'Hardware',      N'Memoria visivel ao SQL Server (MB)',  CAST(i.visible_target_kb / 1024 AS NVARCHAR(256))),
                    (14, N'Hardware',      N'Memoria em uso pelo SQL Server (MB)', CAST(i.committed_kb / 1024 AS NVARCHAR(256))),
                    (15, N'Caminhos',      N'Dados',                               CAST(SERVERPROPERTY('InstanceDefaultDataPath') AS NVARCHAR(256))),
                    (16, N'Caminhos',      N'Log',                                 CAST(SERVERPROPERTY('InstanceDefaultLogPath') AS NVARCHAR(256))),
                    (17, N'Caminhos',      N'Backup',                              CAST(SERVERPROPERTY('InstanceDefaultBackupPath') AS NVARCHAR(256))),
                    (18, N'Caminhos',      N'ERRORLOG',                            CAST(SERVERPROPERTY('ErrorLogFileName') AS NVARCHAR(256))),
                    (19, N'Rede',          N'TCP/IP habilitado',                   CAST(@TcpHabilitado AS NVARCHAR(256))),
                    (20, N'Rede',          N'Porta TCP em uso',                    CAST(ISNULL(@PortaTCP, N'Nenhuma') AS NVARCHAR(256))),
                    (21, N'Rede',          N'Porta do DAC',                        CAST(@PortaDAC AS NVARCHAR(256)))) f (Ordem, Grupo, Item, Valor)
   ORDER BY f.Ordem;
GO

-- 01.2 - Servicos
-- O Instant File Initialization so vale para o servico do Database Engine
SELECT servicename       AS Servico,
       service_account   AS Conta,
       startup_type_desc AS TipoInicio,
       status_desc       AS Situacao,
       CASE WHEN [filename] NOT LIKE N'%sqlservr.exe%'      THEN N'Nao se aplica'
            WHEN instant_file_initialization_enabled = N'Y' THEN N'Habilitado'
            ELSE N'Desabilitado'
             END         AS InstantFileInitialization
  FROM sys.dm_server_services;
GO

-- 1.3. Conexoes abertas por protocolo e porta
-- So mostra a porta se houver alguem conectado por TCP. Se vier apenas "Shared memory", a porta sai do item 01.1 ou do ERRORLOG (item 3.4)
  SELECT net_transport  AS Protocolo,
         local_tcp_port AS Porta,
         COUNT(*)       AS Conexoes
    FROM sys.dm_exec_connections
GROUP BY net_transport, local_tcp_port;
GO

-- 01.4 - Opcoes do sp_configure diferentes do padrao
-- sys.configurations nao guarda o valor padrao, entao ele precisa vir de uma lista
DROP TABLE IF EXISTS #Padrao;
CREATE TABLE #Padrao
(
	Opcao NVARCHAR(35) COLLATE DATABASE_DEFAULT PRIMARY KEY,
	Valor INT NOT NULL
);

INSERT INTO #Padrao (Opcao, Valor)
VALUES (N'ADR cleaner retry timeout (min)',            15),
       (N'ADR Cleaner Thread Count',                    1),
       (N'ADR Preallocation Factor',                    4),
       (N'allow filesystem enumeration',                1),
       (N'clr strict security',                         1),
       (N'cost threshold for parallelism',              5),
       (N'cursor threshold',                           -1),
       (N'Data processed daily limit in TB',   2147483647),
       (N'Data processed monthly limit in TB', 2147483647),
       (N'Data processed weekly limit in TB',  2147483647),
       (N'default full-text language',               1033),
       (N'default trace enabled',                       1),
       (N'ft crawl bandwidth (max)',                  100),
       (N'ft notify bandwidth (max)',                 100),
       (N'max full-text crawl range',                   4),
       (N'max server memory (MB)',             2147483647),
       (N'max text repl size (B)',                  65536),
       (N'min memory per query (KB)',                1024),
       (N'nested triggers',                             1),
       (N'network packet size (B)',                  4096),
       (N'openrowset auto_create_statistics',           1),
       (N'PH timeout (s)',                             60),
       (N'polybase network encryption',                 1),
       (N'query wait (s)',                             -1),
       (N'remote access',                               1),
       (N'remote login timeout (s)',                   10),
       (N'remote query timeout (s)',                  600),
       (N'server trigger recursion',                    1),
       (N'SMO and DMO XPs',                             1),
       (N'two digit year cutoff',                    2049);

   SELECT c.[name]                    AS Opcao,
          ISNULL(p.Valor, 0)          AS Padrao,
          CAST(c.[value] AS INT)      AS Configurado,
          CAST(c.value_in_use AS INT) AS EmUso
     FROM sys.configurations c
LEFT JOIN #Padrao            p ON p.Opcao = c.[name] COLLATE DATABASE_DEFAULT
    WHERE c.[name] NOT LIKE N'version % part of SQL Server'
      AND (CAST(c.[value] AS INT) <> ISNULL(p.Valor, 0)
           OR (c.[value] <> c.value_in_use AND c.[name] <> N'min server memory (MB)'))
 ORDER BY c.[name];
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 02 (Bancos de dados)
------------------------------------------------------------------------------------------------------------------------------------------

-- 02.1 - Lista de bancos
-- O filtro por server_name eh importante: o RESTORE copia para o msdb o historico do backup de origem, que pode ter sido feito em outro servidor
-- Sem o filtro, um banco que nunca teve backup aqui aparece como se tivesse
-- No tempdb, a sys.master_files mostra o tamanho inicial dos arquivos, e nao o atual
     SELECT d.[name]                                             AS Banco,
            d.state_desc                                         AS Situacao,
            f.DadosMB,
            f.LogMB,
            d.recovery_model_desc                                AS RecoveryModel,
            d.[compatibility_level]                              AS CompatibilityLevel,
            ISNULL(SUSER_SNAME(d.owner_sid), N'(nao resolvido)') AS [Owner],
            d.collation_name                                     AS Collation,
            d.page_verify_option_desc                            AS PageVerify,
            b.UltimoBackupFull
       FROM sys.databases d
       JOIN (  SELECT database_id,
                      CAST(SUM(CASE WHEN [type_desc] = N'ROWS' THEN CAST([size] AS BIGINT) ELSE 0 END) / 128.0 AS DECIMAL(18,2)) AS DadosMB,
                      CAST(SUM(CASE WHEN [type_desc] = N'LOG'  THEN CAST([size] AS BIGINT) ELSE 0 END) / 128.0 AS DECIMAL(18,2)) AS LogMB
                 FROM sys.master_files
             GROUP BY database_id) f ON f.database_id = d.database_id
OUTER APPLY (SELECT MAX(bs.backup_finish_date) AS UltimoBackupFull
               FROM msdb.dbo.backupset bs
              WHERE bs.[database_name] = d.[name]
                AND bs.[type] = 'D'
                AND bs.server_name = CAST(SERVERPROPERTY('ServerName') AS NVARCHAR(128))) b
   ORDER BY d.database_id;
GO

-- 02.2 - Backups full registrados no msdb, mas feitos em outro servidor. Eles nao contam como backup desta instancia
  SELECT [database_name]    AS Banco,
         server_name        AS ServidorOrigem,
         backup_finish_date AS DataBackup,
         is_copy_only       AS CopyOnly
    FROM msdb.dbo.backupset
   WHERE [type] = 'D'
     AND server_name <> CAST(SERVERPROPERTY('ServerName') AS NVARCHAR(128))
ORDER BY backup_finish_date DESC;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 03 (Leitura do ERRORLOG)
------------------------------------------------------------------------------------------------------------------------------------------

-- 03.1 - Arquivos existentes: o 0 e o atual, e quanto maior o numero, mais antigo
EXEC sys.sp_enumerrorlogs;
GO

-- 03.2 - Mensagens de inicializacao
DROP TABLE IF EXISTS #ErrorLog;
CREATE TABLE #ErrorLog
(
	Linha    INT IDENTITY(1,1) PRIMARY KEY,
	DataHora DATETIME,
	Processo NVARCHAR(50),
	Texto    NVARCHAR(MAX)
);

-- Parametros: numero do arquivo (0 = atual) e tipo de log (1 = SQL Server, 2 = SQL Server Agent)
INSERT INTO #ErrorLog (DataHora, Processo, Texto)
EXEC sys.sp_readerrorlog 0, 1;

-- A inicializacao termina em "Recovery is complete". Se nada voltar aqui, o log foi reciclado com a instancia no ar: leia o arquivo 1, o 2...
  SELECT Linha,
         DataHora,
         Processo,
         Texto
    FROM #ErrorLog
   WHERE Linha <= (SELECT MIN(Linha)
                     FROM #ErrorLog
                    WHERE Texto LIKE N'Recovery is complete%')
ORDER BY Linha;

-- 03.3 - Mensagens depois da inicializacao, agrupadas pelo comeco do texto. Assim, um aviso que se repete o dia todo vira uma linha so
  SELECT Texto         AS Mensagem,
         COUNT(*)      AS Ocorrencias,
         MIN(DataHora) AS Primeira,
         MAX(DataHora) AS Ultima
    FROM #ErrorLog
   WHERE Linha > (SELECT MIN(Linha)
                    FROM #ErrorLog
                   WHERE Texto LIKE N'Recovery is complete%')
GROUP BY Texto
ORDER BY Ocorrencias DESC;

-- 3.4. Portas em que a instancia esta escutando, para conferir com o item 01.1
  SELECT DataHora,
         Texto
    FROM #ErrorLog
   WHERE Texto LIKE N'Server is listening on%'
      OR Texto LIKE N'Dedicated admin connection%'
ORDER BY Linha;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 04 (Conferencia pela linha de comando)
------------------------------------------------------------------------------------------------------------------------------------------

-- O script se encontra no arquivo "Script_Tarefa01_04.ps1"

------------------------------------------------------------------------------------------------------------------------------------------
-- 05 (Quantas CUs a instancia esta atrasada)
------------------------------------------------------------------------------------------------------------------------------------------

-- Lista de builds: https://learn.microsoft.com/en-us/troubleshoot/sql/releases/sqlserver-2022/build-versions
-- Consulta em 22/12/2026: a mais recente era a CU28 (KB5125472), build 16.0.4325.4, de 12/11/2026
DECLARE @UltimaCU INT = 28,
        @CUAtual  NVARCHAR(128) = CAST(SERVERPROPERTY('ProductUpdateLevel') AS NVARCHAR(128));

SELECT CAST(SERVERPROPERTY('ProductVersion') AS NVARCHAR(128))               AS BuildAtual,
       ISNULL(@CUAtual, N'Nenhuma')                                          AS CUAtual,
       CONCAT(N'CU', @UltimaCU)                                              AS CUMaisRecente,
       @UltimaCU - ISNULL(TRY_CAST(REPLACE(@CUAtual, N'CU', N'') AS INT), 0) AS CUsAtrasadas;
GO

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  Sem CU nao quer dizer sem atualizacao:                                                                                                              ##--
--##                                                                                                                                                      ##--
--##  - O SQL Server 2022 tem dois caminhos de atualizacao: o GDR traz correcoes de seguranca, e a CU traz tambem as correcoes de bugs                    ##--
--##                                                                                                                                                      ##--
--##  - Uma instancia RTM que so recebeu GDR mostra ProductLevel = RTM e ProductUpdateLevel = NULL, mas o build ja nao eh o 16.0.1000.6                   ##--
--##    E o KB em ProductUpdateReference que mostra qual atualizacao foi aplicada                                                                         ##--
--##                                                                                                                                                      ##--
--##  - Aplicar uma CU leva a instancia para o caminho das CUs, e dali em diante as correcoes de seguranca vem nos pacotes "CU + GDR"                     ##--
--##    Para voltar ao caminho GDR, e preciso desinstalar a CU                                                                                            ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--

------------------------------------------------------------------------------------------------------------------------------------------
-- Respostas do tópico "Para pesquisar"
------------------------------------------------------------------------------------------------------------------------------------------

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  page_verify_option: verifica a integridade das paginas de dados (data pages) durante operacoes de gravacao e leitura                                ##--
--##                                                                                                                                                      ##--
--##  - NONE (0): Nao verifica nada. A corrupcao so aparece quando alguma consulta falha ou devolve dado errado                                           ##--
--##  - TORN_PAGE_DETECTION (1): Marca cada setor de 512 bytes da pagina. So percebe a escrita que ficou pela metade                                      ##--
--##  - CHECKSUM (2): Grava um checksum da pagina inteira e confere na leitura. Se nao bater, devolve o erro 824                                          ##--
--##                                                                                                                                                      ##--
--##  Owner do banco: Por que nao deixar no login de quem criou                                                                                           ##--
--##                                                                                                                                                      ##--
--##  - O owner entra no banco como dbo, ou seja, tem controle total sobre ele, mesmo que ninguem tenha dado essa permissao                               ##--
--##  - Se a pessoa sai da empresa e o login eh removido, o owner deixa de ser resolvido, e o que depende dele (EXECUTE AS OWNER, por ex.) falha          ##--
--##  - O sa existe em toda instancia, com o mesmo SID (0x01), e continua valendo como owner mesmo desabilitado                                           ##--
--##  - Cuidado: com owner sa e TRUSTWORTHY ON, um db_owner consegue virar sysadmin. Deixe TRUSTWORTHY OFF nos bancos de usuario                          ##--
--##                                                                                                                                                      ##--
--##  ERRORLOG: Onde fica e quantos arquivos sao mantidos                                                                                                 ##--
--##                                                                                                                                                      ##--
--##  - Fica na pasta Log da instancia. O caminho vem do parametro de inicializacao -e e aparece no item 01.1                                             ##--
--##  - Um arquivo novo comeca a cada restart ou com sp_cycle_errorlog, e o mais antigo e apagado. O limite pode subir ate 99                             ##--
--##  - Com poucos arquivos, alguns restarts seguidos apagam justamente o log que explicaria o problema                                                   ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--
