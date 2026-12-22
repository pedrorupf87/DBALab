
USE [master]
GO

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  BibliotecaLab:                                                                                                                                      ##--
--##                                                                                                                                                      ##--
--##  Como executar:                                                                                                                                      ##--
--##                                                                                                                                                      ##--
--##  - A secao 02 APAGA e recria o BibliotecaLab: So rode de novo se quiser recomecar do zero                                                            ##--
--##    Depois da secao 11, para voltar ao banco carregado, basta realizar o RESTORE do Item 9.4                                                          ##--
--##                                                                                                                                                      ##--
--##  - E preciso executar as secoes na ordem em que aparecem no script: 01 a 08, 10, 11, 09 e 12                                                         ##--
--##    A 09 vem depois da 11 de proposito, pois ela mede o custo de alterar a tabela de emprestimos ja carregada                                         ##--
--##                                                                                                                                                      ##--
--##  - Antes da secao 02, confira as pastas C:\SQLData\BibliotecaLab e C:\SQLBackup\BibliotecaLab. O script cria as duas, se nao existirem...            ##--
--##    E bom reservar uns 3 GB livres, considerando um recovery FULL, onde o log guarda a carga inteira ate o primeiro backup de log                     ##--
--##                                                                                                                                                      ##--
--##  - Varios blocos geram erro de proposito. Eles estao marcados com "ERRO ESPERADO"                                                                    ##--
--##                                                                                                                                                      ##--
--##  - No sqlcmd, use -I (QUOTED_IDENTIFIER ON) em qualquer script que grave em operacao.Emprestimo. A tabela tem indice filtrado e coluna               ##--
--##    calculada persistida, e gravar nela com a opcao OFF da o erro 1934. O SSMS ja conecta com ON                                                      ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--

-- Configuram o comportamento do SQL Server para garantir maior compatibilidade com os padroes ANSI/ISO do SQL,
-- padronizando o tratamento de valores nulos, strings, erros e interpretacao das instrucoes SQL
SET ANSI_NULLS, ANSI_PADDING, ANSI_WARNINGS, ARITHABORT, CONCAT_NULL_YIELDS_NULL, QUOTED_IDENTIFIER ON;

-- Determina se o SQL Server deve gerar um erro quando uma operacao matematica resulta em perda de precisao
SET NUMERIC_ROUNDABORT OFF;

-- Evita que o SQL Server envie mensagens informando quantas linhas foram afetadas por cada instrucao SQL
SET NOCOUNT ON;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 01 (Normalizacao da planilha)
------------------------------------------------------------------------------------------------------------------------------------------

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  1FN: Um valor por celula, sem grupos repetidos                                                                                                      ##--
--##                                                                                                                                                      ##--
--##  - "Telefones" guarda uma lista ("35 99999-0000, 35 3222-1111"): vira LeitorTelefone, uma linha por telefone                                         ##--
--##  - "Autores" tambehm e uma lista: vira Autor + LivroAutor, porque um livro pode ter N autores e um autor pode ter N livros                            ##--
--##                                                                                                                                                      ##--
--##  2FN: Nada pode depender so de um pedaco da chave                                                                                                    ##--
--##                                                                                                                                                      ##--
--##  - Na planilha, cada linha e identificada por CPF, ISBN, Unidade, DataEmprestimo                                                                     ##--
--##  - Nome do leitor depende so do CPF, virando "Leitor"                                                                                                ##--
--##  - Titulo e editora dependem so do ISBN: vira "Livro"                                                                                                ##--
--##  - A biblioteca tem varios exemplares do mesmo livro. Quem e emprestado e o exemplar, nao o titulo, surgindo "Exemplar"                              ##--
--##                                                                                                                                                      ##--
--##  3FN: Nenhuma coluna pode depender de outra coluna que nao seja a chave                                                                              ##--
--##                                                                                                                                                      ##--
--##  - ISBN -> Editora -> CidadeEditora: a cidade depende da editora, nao do livro. Vira Editora                                                         ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--

------------------------------------------------------------------------------------------------------------------------------------------
-- 02 (Criacao do banco)
------------------------------------------------------------------------------------------------------------------------------------------

-- xp_create_subdir nao da erro se a pasta ja existir. Quem cria e a conta de servico da instancia, que ja fica com permissao nela
EXEC master.sys.xp_create_subdir N'C:\SQLData\BibliotecaLab\Data';
EXEC master.sys.xp_create_subdir N'C:\SQLData\BibliotecaLab\Log';
EXEC master.sys.xp_create_subdir N'C:\SQLBackup\BibliotecaLab';
GO

-- Derruba as conexoes abertas antes do DROP, senao ele falha com "database is in use"
IF DB_ID(N'BibliotecaLab') IS NOT NULL
BEGIN
	ALTER DATABASE BibliotecaLab SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
	DROP DATABASE BibliotecaLab;
END;
GO

CREATE DATABASE BibliotecaLab
ON PRIMARY
(
	NAME       = N'BibliotecaLab',
	FILENAME   = N'C:\SQLData\BibliotecaLab\Data\BibliotecaLab.mdf',
	SIZE       = 512MB,
	MAXSIZE    = UNLIMITED,
	FILEGROWTH = 256MB
)
LOG ON
(
	NAME       = N'BibliotecaLab_log',
	FILENAME   = N'C:\SQLData\BibliotecaLab\Log\BibliotecaLab_log.ldf',
	SIZE       = 256MB,
	MAXSIZE    = UNLIMITED,
	FILEGROWTH = 256MB
);
GO

ALTER DATABASE BibliotecaLab SET RECOVERY FULL;
ALTER DATABASE BibliotecaLab SET PAGE_VERIFY CHECKSUM;

-- Dono explicito: sem isso, o dono vira o login que criou o banco
ALTER AUTHORIZATION ON DATABASE::BibliotecaLab TO sa;
GO

SELECT d.[name],
       d.recovery_model_desc,
       f.[name]                                                                AS NomeLogico,
       f.physical_name,
       f.[size] / 128                                                          AS TamanhoMB,
       CASE WHEN f.is_percent_growth = 1 THEN N'%' ELSE N'MB' END              AS TipoCrescimento,
       CASE WHEN f.is_percent_growth = 1 THEN f.growth ELSE f.growth / 128 END AS Crescimento
  FROM sys.databases    d
  JOIN sys.master_files f ON f.database_id = d.database_id
 WHERE d.[name] = N'BibliotecaLab';
GO

-- Ateh o primeiro backup full, o FULL e "de fachada": o log se trunca sozinho a cada checkpoint, como no SIMPLE
SELECT DB_NAME(database_id) AS Banco, 
       last_log_backup_lsn 
  FROM sys.database_recovery_status 
 WHERE database_id = DB_ID(N'BibliotecaLab');

BACKUP DATABASE BibliotecaLab TO DISK = N'C:\SQLBackup\BibliotecaLab\BibliotecaLab_inicial.bak' 
  WITH FORMAT, INIT, CHECKSUM, COMPRESSION, NAME = N'BibliotecaLab - full inicial';

-- Aqui o log so e liberado com BACKUP LOG
SELECT DB_NAME(database_id) AS Banco, 
       last_log_backup_lsn 
  FROM sys.database_recovery_status 
 WHERE database_id = DB_ID(N'BibliotecaLab');
GO

USE BibliotecaLab;
GO

-- Trava de seguranca onde, se o USE BibliotecaLab falhar, nenhum lote seguinte executa ate um SET NOEXEC OFF
IF DB_NAME() <> N'BibliotecaLab'
BEGIN
	RAISERROR(N'Contexto errado: este script so roda no BibliotecaLab. Execucao interrompida', 16, 1);
	SET NOEXEC ON;
END;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 03 (Schemas e tipos de dados)
------------------------------------------------------------------------------------------------------------------------------------------

-- CREATE SCHEMA precisa ser o primeiro comando do lote, por isso o EXEC
IF SCHEMA_ID(N'cadastro') IS NULL EXEC (N'CREATE SCHEMA cadastro AUTHORIZATION dbo');
IF SCHEMA_ID(N'operacao') IS NULL EXEC (N'CREATE SCHEMA operacao AUTHORIZATION dbo');
IF SCHEMA_ID(N'auditoria') IS NULL EXEC (N'CREATE SCHEMA auditoria AUTHORIZATION dbo');
GO

CREATE TABLE cadastro.Unidade
(
	UnidadeID SMALLINT IDENTITY(1,1) NOT NULL,
	Nome      NVARCHAR(100) NOT NULL
);

CREATE TABLE cadastro.Editora
(
	EditoraID INT IDENTITY(1,1) NOT NULL,
	Nome      NVARCHAR(150) NOT NULL,
	Cidade    NVARCHAR(100) NOT NULL
);

CREATE TABLE cadastro.Autor
(
	AutorID INT IDENTITY(1,1) NOT NULL,
	Nome    NVARCHAR(150) NOT NULL
);

CREATE TABLE cadastro.Livro
(
	LivroID   INT IDENTITY(1,1) NOT NULL,
	ISBN      CHAR(13) NOT NULL,
	Titulo    NVARCHAR(250) NOT NULL,
	EditoraID INT NOT NULL
);

CREATE TABLE cadastro.LivroAutor
(
	LivroID INT NOT NULL,
	AutorID INT NOT NULL
);

CREATE TABLE cadastro.Exemplar
(
	ExemplarID INT IDENTITY(1,1) NOT NULL,
	LivroID    INT NOT NULL,
	UnidadeID  SMALLINT NOT NULL,
	Situacao   VARCHAR(12) NOT NULL
);

CREATE TABLE cadastro.Leitor
(
	LeitorID INT IDENTITY(1,1) NOT NULL,
	CPF      CHAR(11) NOT NULL,
	Nome     NVARCHAR(150) NOT NULL,
	Endereco NVARCHAR(250) NULL
);

-- Telefone so com digitos: DDD + numero (10 para fixo, 11 para celular)
CREATE TABLE cadastro.LeitorTelefone
(
	LeitorID INT NOT NULL,
	Telefone VARCHAR(11) NOT NULL
);

CREATE TABLE operacao.Emprestimo
(
	EmprestimoID    INT IDENTITY(1,1) NOT NULL,
	NumeroProtocolo INT NOT NULL,
	LeitorID        INT NOT NULL,
	ExemplarID      INT NOT NULL,
	UnidadeID       SMALLINT NOT NULL,
	DataEmprestimo  DATE NOT NULL,
	DataPrevista    DATE NOT NULL,
	DataDevolucao   DATE NULL
);

CREATE TABLE operacao.Multa
(
	EmprestimoID  INT NOT NULL,
	Valor         DECIMAL(10,2) NOT NULL,
	DataPagamento DATE NULL
);

CREATE TABLE operacao.Reserva
(
	ReservaID       INT IDENTITY(1,1) NOT NULL,
	NumeroProtocolo INT NOT NULL,
	LeitorID        INT NOT NULL,
	LivroID         INT NOT NULL,
	UnidadeID       SMALLINT NOT NULL,
	DataReserva     DATE NOT NULL,
	DataExpiracao   DATE NOT NULL,
	Situacao        VARCHAR(10) NOT NULL
);

CREATE TABLE auditoria.EmprestimoLog
(
	EmprestimoLogID BIGINT IDENTITY(1,1) NOT NULL,
	EmprestimoID    INT NOT NULL,
	NumeroProtocolo INT NOT NULL,
	DataHora        DATETIME2(3) NOT NULL,
	Usuario         SYSNAME NOT NULL
);
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 04 (Constraints com nomes)
------------------------------------------------------------------------------------------------------------------------------------------

-- PRIMARY KEY
ALTER TABLE cadastro.Unidade        ADD CONSTRAINT PK_Unidade        PRIMARY KEY CLUSTERED (UnidadeID);
ALTER TABLE cadastro.Editora        ADD CONSTRAINT PK_Editora        PRIMARY KEY CLUSTERED (EditoraID);
ALTER TABLE cadastro.Autor          ADD CONSTRAINT PK_Autor          PRIMARY KEY CLUSTERED (AutorID);
ALTER TABLE cadastro.Livro          ADD CONSTRAINT PK_Livro          PRIMARY KEY CLUSTERED (LivroID);
ALTER TABLE cadastro.LivroAutor     ADD CONSTRAINT PK_LivroAutor     PRIMARY KEY CLUSTERED (LivroID, AutorID);
ALTER TABLE cadastro.Exemplar       ADD CONSTRAINT PK_Exemplar       PRIMARY KEY CLUSTERED (ExemplarID);
ALTER TABLE cadastro.Leitor         ADD CONSTRAINT PK_Leitor         PRIMARY KEY CLUSTERED (LeitorID);
ALTER TABLE cadastro.LeitorTelefone ADD CONSTRAINT PK_LeitorTelefone PRIMARY KEY CLUSTERED (LeitorID, Telefone);
ALTER TABLE operacao.Emprestimo     ADD CONSTRAINT PK_Emprestimo     PRIMARY KEY CLUSTERED (EmprestimoID);
ALTER TABLE operacao.Multa          ADD CONSTRAINT PK_Multa          PRIMARY KEY CLUSTERED (EmprestimoID);
ALTER TABLE operacao.Reserva        ADD CONSTRAINT PK_Reserva        PRIMARY KEY CLUSTERED (ReservaID);
ALTER TABLE auditoria.EmprestimoLog ADD CONSTRAINT PK_EmprestimoLog  PRIMARY KEY CLUSTERED (EmprestimoLogID);
GO

-- UNIQUE KEY. Autor fica de fora, pois podem existir homonimos
ALTER TABLE cadastro.Unidade    ADD CONSTRAINT UQ_Unidade_Nome               UNIQUE (Nome);
ALTER TABLE cadastro.Editora    ADD CONSTRAINT UQ_Editora_Nome               UNIQUE (Nome);
ALTER TABLE cadastro.Livro      ADD CONSTRAINT UQ_Livro_ISBN                 UNIQUE (ISBN);
ALTER TABLE cadastro.Leitor     ADD CONSTRAINT UQ_Leitor_CPF                 UNIQUE (CPF);
ALTER TABLE operacao.Emprestimo ADD CONSTRAINT UQ_Emprestimo_NumeroProtocolo UNIQUE (NumeroProtocolo);
ALTER TABLE operacao.Reserva    ADD CONSTRAINT UQ_Reserva_NumeroProtocolo    UNIQUE (NumeroProtocolo);

-- Um exemplar so pode estar em um emprestimo aberto por vez
CREATE UNIQUE INDEX UX_Emprestimo_ExemplarAberto ON operacao.Emprestimo (ExemplarID) WHERE DataDevolucao IS NULL;
GO

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  Em cenarios de delete, deve-se considerar algumas regras:                                                                                           ##--
--##                                                                                                                                                      ##--
--##  - NO ACTION (o padrao) sempre que o filho tem valor proprio. Excluir editora, livro, exemplar ou unidade em uso e proibido                          ##--
--##                                                                                                                                                      ##--
--##  - Excluir um leitor: NO ACTION em Emprestimo e Reserva. CASCADE apagaria o historico da biblioteca, e SET NULL deixaria emprestimo sem dono         ##--
--##    Se o leitor pedir a exclusao dos dados (e.g. por conta da LGPD), o caminho e anonimizar nome, CPF e endereco, e nao apagar a linha                ##--
--##    (Anonimizar usando UNIQUEIDENTIFIER e valido, mas nao sei se seria tao performatico...e uma ideia, mas pode nao ser inteligente...)               ##--
--##                                                                                                                                                      ##--
--##  - Ja um leitor sem movimento pode ser excluido, e os telefones vao junto (CASCADE), porque nao significam nada sem ele...                           ##--
--##                                                                                                                                                      ##--
--##  - CASCADE tambem em LivroAutor -> Livro (uma vez que o vinculo morre com o livro...)                                                                ##--
--##    e em Multa -> Emprestimo (obviamente, a multa nao existe sem o emprestimo...)                                                                     ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--

ALTER TABLE cadastro.Livro          ADD CONSTRAINT FK_Livro_Editora         FOREIGN KEY (EditoraID)    REFERENCES cadastro.Editora    (EditoraID);
ALTER TABLE cadastro.LivroAutor     ADD CONSTRAINT FK_LivroAutor_Livro      FOREIGN KEY (LivroID)      REFERENCES cadastro.Livro      (LivroID)      ON DELETE CASCADE;
ALTER TABLE cadastro.LivroAutor     ADD CONSTRAINT FK_LivroAutor_Autor      FOREIGN KEY (AutorID)      REFERENCES cadastro.Autor      (AutorID);
ALTER TABLE cadastro.Exemplar       ADD CONSTRAINT FK_Exemplar_Livro        FOREIGN KEY (LivroID)      REFERENCES cadastro.Livro      (LivroID);
ALTER TABLE cadastro.Exemplar       ADD CONSTRAINT FK_Exemplar_Unidade      FOREIGN KEY (UnidadeID)    REFERENCES cadastro.Unidade    (UnidadeID);
ALTER TABLE cadastro.LeitorTelefone ADD CONSTRAINT FK_LeitorTelefone_Leitor FOREIGN KEY (LeitorID)     REFERENCES cadastro.Leitor     (LeitorID)     ON DELETE CASCADE;
ALTER TABLE operacao.Emprestimo     ADD CONSTRAINT FK_Emprestimo_Leitor     FOREIGN KEY (LeitorID)     REFERENCES cadastro.Leitor     (LeitorID);
ALTER TABLE operacao.Emprestimo     ADD CONSTRAINT FK_Emprestimo_Exemplar   FOREIGN KEY (ExemplarID)   REFERENCES cadastro.Exemplar   (ExemplarID);
ALTER TABLE operacao.Emprestimo     ADD CONSTRAINT FK_Emprestimo_Unidade    FOREIGN KEY (UnidadeID)    REFERENCES cadastro.Unidade    (UnidadeID);
ALTER TABLE operacao.Multa          ADD CONSTRAINT FK_Multa_Emprestimo      FOREIGN KEY (EmprestimoID) REFERENCES operacao.Emprestimo (EmprestimoID) ON DELETE CASCADE;
ALTER TABLE operacao.Reserva        ADD CONSTRAINT FK_Reserva_Leitor        FOREIGN KEY (LeitorID)     REFERENCES cadastro.Leitor     (LeitorID);
ALTER TABLE operacao.Reserva        ADD CONSTRAINT FK_Reserva_Livro         FOREIGN KEY (LivroID)      REFERENCES cadastro.Livro      (LivroID);
ALTER TABLE operacao.Reserva        ADD CONSTRAINT FK_Reserva_Unidade       FOREIGN KEY (UnidadeID)    REFERENCES cadastro.Unidade    (UnidadeID);

-- auditoria.EmprestimoLog nao tem FK de proposito, pois o registro de auditoria DEVE EXISTIR, mesmo com a exclusao do emprestimo
GO

-- CHECK para barrar o que for falso. Com DataDevolucao NULL o resultado passa, sendo o cenario de emprestimo aberto
ALTER TABLE cadastro.Leitor         ADD CONSTRAINT CK_Leitor_CPF               CHECK (CPF COLLATE Latin1_General_BIN2 NOT LIKE '%[^0-9]%');
ALTER TABLE cadastro.Livro          ADD CONSTRAINT CK_Livro_ISBN               CHECK (ISBN COLLATE Latin1_General_BIN2 NOT LIKE '%[^0-9]%');
ALTER TABLE cadastro.LeitorTelefone ADD CONSTRAINT CK_LeitorTelefone_Telefone  CHECK (Telefone COLLATE Latin1_General_BIN2 NOT LIKE '%[^0-9]%' AND LEN(Telefone) >= 10);
ALTER TABLE cadastro.Exemplar       ADD CONSTRAINT CK_Exemplar_Situacao        CHECK (Situacao IN ('Disponivel', 'Emprestado', 'Reservado', 'Manutencao', 'Extraviado'));
ALTER TABLE operacao.Emprestimo     ADD CONSTRAINT CK_Emprestimo_DataPrevista  CHECK (DataPrevista  >= DataEmprestimo);
ALTER TABLE operacao.Emprestimo     ADD CONSTRAINT CK_Emprestimo_DataDevolucao CHECK (DataDevolucao >= DataEmprestimo);
ALTER TABLE operacao.Multa          ADD CONSTRAINT CK_Multa_Valor              CHECK (Valor >= 0);
ALTER TABLE operacao.Reserva        ADD CONSTRAINT CK_Reserva_DataExpiracao    CHECK (DataExpiracao >= DataReserva);
ALTER TABLE operacao.Reserva        ADD CONSTRAINT CK_Reserva_Situacao         CHECK (Situacao IN ('Ativa', 'Atendida', 'Cancelada', 'Expirada'));
GO

-- A SEQUENCE do exercicio 05 nasce aqui porque dois DEFAULTs dependem dela
-- (Tomei uns tocos por conta disso...)
CREATE SEQUENCE operacao.SeqProtocolo AS INT START WITH 1 INCREMENT BY 1 NO CYCLE CACHE 1000;
GO

-- Default
ALTER TABLE cadastro.Exemplar       ADD CONSTRAINT DF_Exemplar_Situacao          DEFAULT ('Disponivel')                         FOR Situacao;
ALTER TABLE operacao.Emprestimo     ADD CONSTRAINT DF_Emprestimo_NumeroProtocolo DEFAULT (NEXT VALUE FOR operacao.SeqProtocolo) FOR NumeroProtocolo;
ALTER TABLE operacao.Emprestimo     ADD CONSTRAINT DF_Emprestimo_DataEmprestimo  DEFAULT (CAST(GETDATE() AS DATE))              FOR DataEmprestimo;
ALTER TABLE operacao.Reserva        ADD CONSTRAINT DF_Reserva_NumeroProtocolo    DEFAULT (NEXT VALUE FOR operacao.SeqProtocolo) FOR NumeroProtocolo;
ALTER TABLE operacao.Reserva        ADD CONSTRAINT DF_Reserva_DataReserva        DEFAULT (CAST(GETDATE() AS DATE))              FOR DataReserva;
ALTER TABLE operacao.Reserva        ADD CONSTRAINT DF_Reserva_Situacao           DEFAULT ('Ativa')                              FOR Situacao;
ALTER TABLE auditoria.EmprestimoLog ADD CONSTRAINT DF_EmprestimoLog_DataHora     DEFAULT (SYSDATETIME())                        FOR DataHora;
ALTER TABLE auditoria.EmprestimoLog ADD CONSTRAINT DF_EmprestimoLog_Usuario      DEFAULT (ORIGINAL_LOGIN())                     FOR Usuario;
GO

-- Nenhuma constraint pode ter nome gerado pelo sistema (o resultado precisa vir vazio)
   SELECT OBJECT_SCHEMA_NAME(parent_object_id) AS [Schema], 
          OBJECT_NAME(parent_object_id)        AS Tabela, 
   	      [name] 
     FROM sys.key_constraints
    WHERE is_system_named = 1

UNION ALL

   SELECT OBJECT_SCHEMA_NAME(parent_object_id),
          OBJECT_NAME(parent_object_id),
   	      [name]
     FROM sys.foreign_keys
    WHERE is_system_named = 1

UNION ALL

   SELECT OBJECT_SCHEMA_NAME(parent_object_id),
          OBJECT_NAME(parent_object_id),
		  [name]
	 FROM sys.check_constraints
	WHERE is_system_named = 1

UNION ALL

   SELECT OBJECT_SCHEMA_NAME(parent_object_id),
          OBJECT_NAME(parent_object_id),
          [name]
     FROM sys.default_constraints
	WHERE is_system_named = 1;
GO

-- 04.1. As tres linhas da planilha (la do github...), agora no modelo normalizado, servindo de base para os testes
INSERT INTO cadastro.Unidade (Nome)
     VALUES (N'Centro'), (N'Bairro Alto');

INSERT INTO cadastro.Editora (Nome, Cidade)
     VALUES (N'Cia das Letras', N'Sao Paulo'), (N'L&PM', N'Porto Alegre');

INSERT INTO cadastro.Autor (Nome)
     VALUES (N'Machado de Assis'), (N'Yuval Harari');

INSERT INTO cadastro.Livro (ISBN, Titulo, EditoraID)
     VALUES ('9788535910663', N'Dom Casmurro', 1), ('9788525432186', N'Sapiens', 2);

INSERT INTO cadastro.LivroAutor (LivroID, AutorID)
     VALUES (1, 1), (2, 2);

INSERT INTO cadastro.Leitor (CPF, Nome, Endereco)
     VALUES ('12345678901', N'Ana Souza',  N'Rua das Flores, 100 - Centro'),
            ('98765432100', N'Bruno Lima', N'Avenida Brasil, 2000 - Bairro Alto');

INSERT INTO cadastro.LeitorTelefone (LeitorID, Telefone)
     VALUES (1, '35999990000'), (1, '3532221111'), (2, '11988887777');

-- Exemplares 1 a 4: dois de Dom Casmurro e um de Sapiens no Centro, e mais um Dom Casmurro no Bairro Alto
INSERT INTO cadastro.Exemplar (LivroID, UnidadeID, Situacao)
     VALUES (1, 1, 'Disponivel'), (2, 1, 'Emprestado'), (1, 2, 'Disponivel'), (1, 1, 'Disponivel');

INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataEmprestimo, DataPrevista, DataDevolucao)
     VALUES (1, 1, 1, '2026-03-01', '2026-03-15', '2026-03-20'),
            (1, 2, 1, '2026-03-01', '2026-03-15', NULL),
            (2, 3, 2, '2026-03-05', '2026-03-19', '2026-03-18');

INSERT INTO operacao.Multa (EmprestimoID, Valor)
     VALUES (1, 7.50);
GO

-- Prova de que nada se perdeu: um SELECT devolve a planilha original. Multa vira 0,00 para devolvido sem multa e NULL para ainda aberto
     SELECT l.Nome                                AS Leitor,
            l.CPF,
            t.Telefones,
            lv.Titulo                             AS Livro,
            lv.ISBN,
            a.Autores,
            ed.Nome                               AS Editora,
            ed.Cidade                             AS CidadeEditora,
            u.Nome                                AS Unidade,
            e.DataEmprestimo,
            e.DataPrevista,
            e.DataDevolucao,
            CASE WHEN e.DataDevolucao IS NOT NULL 
  		         THEN ISNULL(m.Valor, 0) END      AS Multa
       FROM operacao.Emprestimo e
       JOIN cadastro.Leitor     l  ON l.LeitorID = e.LeitorID
       JOIN cadastro.Exemplar   x  ON x.ExemplarID = e.ExemplarID
       JOIN cadastro.Livro      lv ON lv.LivroID = x.LivroID
       JOIN cadastro.Editora    ed ON ed.EditoraID = lv.EditoraID
       JOIN cadastro.Unidade    u  ON u.UnidadeID = e.UnidadeID
  LEFT JOIN operacao.Multa      m  ON m.EmprestimoID = e.EmprestimoID
OUTER APPLY (SELECT STRING_AGG(lt.Telefone, ', ') AS Telefones
               FROM cadastro.LeitorTelefone lt
              WHERE lt.LeitorID = l.LeitorID) t
OUTER APPLY (SELECT STRING_AGG(au.Nome, N', ')    AS Autores
               FROM cadastro.LivroAutor la
               JOIN cadastro.Autor      au ON au.AutorID = la.AutorID
              WHERE la.LivroID = lv.LivroID) a
   ORDER BY e.EmprestimoID;
GO

-- 04.2. Tentando violar cada constraint
-- Cada comando roda numa transacao propria, sempre desfeita. O teste so e ok se o erro citar o nome da constraint esperada
DROP TABLE IF EXISTS #Teste;
CREATE TABLE #Teste
(
	TesteID   INT IDENTITY(1,1) PRIMARY KEY,
	Restricao SYSNAME NOT NULL,
	Comando   NVARCHAR(1000) NOT NULL,
	Erro      INT NULL,
	Mensagem  NVARCHAR(4000) NULL
);

INSERT INTO #Teste (Restricao, Comando)
     VALUES 
       -- PRIMARY KEY
       (N'PK_Unidade',        N'SET IDENTITY_INSERT cadastro.Unidade  ON; INSERT INTO cadastro.Unidade  (UnidadeID, Nome) VALUES (1, N''Outra'');'),
       (N'PK_Editora',        N'SET IDENTITY_INSERT cadastro.Editora  ON; INSERT INTO cadastro.Editora  (EditoraID, Nome, Cidade) VALUES (1, N''Outra'', N''Lavras'');'),
       (N'PK_Autor',          N'SET IDENTITY_INSERT cadastro.Autor    ON; INSERT INTO cadastro.Autor    (AutorID, Nome) VALUES (1, N''Outro'');'),
       (N'PK_Livro',          N'SET IDENTITY_INSERT cadastro.Livro    ON; INSERT INTO cadastro.Livro    (LivroID, ISBN, Titulo, EditoraID) VALUES (1, ''9780000000001'', N''Outro'', 1);'),
       (N'PK_LivroAutor',     N'INSERT INTO cadastro.LivroAutor (LivroID, AutorID) VALUES (1, 1);'),
       (N'PK_Exemplar',       N'SET IDENTITY_INSERT cadastro.Exemplar ON; INSERT INTO cadastro.Exemplar (ExemplarID, LivroID, UnidadeID) VALUES (1, 1, 1);'),
       (N'PK_Leitor',         N'SET IDENTITY_INSERT cadastro.Leitor   ON; INSERT INTO cadastro.Leitor   (LeitorID, CPF, Nome) VALUES (1, ''00000000001'', N''Outro'');'),
       (N'PK_LeitorTelefone', N'INSERT INTO cadastro.LeitorTelefone (LeitorID, Telefone) VALUES (1, ''35999990000'');'),
       (N'PK_Emprestimo',     N'SET IDENTITY_INSERT operacao.Emprestimo ON; INSERT INTO operacao.Emprestimo (EmprestimoID, LeitorID, ExemplarID, UnidadeID, DataPrevista) VALUES (1, 1, 4, 1, ''2099-01-01'');'),
       (N'PK_Multa',          N'INSERT INTO operacao.Multa (EmprestimoID, Valor) VALUES (1, 1);'),
       (N'PK_Reserva',        N'SET IDENTITY_INSERT operacao.Reserva ON; INSERT INTO operacao.Reserva (ReservaID, LeitorID, LivroID, UnidadeID, DataExpiracao) VALUES (1, 1, 1, 1, ''2099-01-01''), (1, 2, 2, 1, ''2099-01-01'');'),
       (N'PK_EmprestimoLog',  N'SET IDENTITY_INSERT auditoria.EmprestimoLog ON; INSERT INTO auditoria.EmprestimoLog (EmprestimoLogID, EmprestimoID, NumeroProtocolo) VALUES (1, 1, 1), (1, 2, 2);'),
       -- UNIQUE
       (N'UQ_Unidade_Nome',               N'INSERT INTO cadastro.Unidade (Nome) VALUES (N''Centro'');'),
       (N'UQ_Editora_Nome',               N'INSERT INTO cadastro.Editora (Nome, Cidade) VALUES (N''L&PM'', N''Curitiba'');'),
       (N'UQ_Livro_ISBN',                 N'INSERT INTO cadastro.Livro (ISBN, Titulo, EditoraID) VALUES (''9788535910663'', N''Dom Casmurro (repetido)'', 1);'),
       (N'UQ_Leitor_CPF',                 N'INSERT INTO cadastro.Leitor (CPF, Nome) VALUES (''12345678901'', N''Ana S.'');'),
       (N'UQ_Emprestimo_NumeroProtocolo', N'INSERT INTO operacao.Emprestimo (NumeroProtocolo, LeitorID, ExemplarID, UnidadeID, DataPrevista) SELECT NumeroProtocolo, 1, 4, 1, ''2099-01-01'' FROM operacao.Emprestimo WHERE EmprestimoID = 1;'),
       (N'UQ_Reserva_NumeroProtocolo',    N'INSERT INTO operacao.Reserva (NumeroProtocolo, LeitorID, LivroID, UnidadeID, DataExpiracao) VALUES (999, 1, 1, 1, ''2099-01-01''), (999, 2, 2, 1, ''2099-01-01'');'),
       (N'UX_Emprestimo_ExemplarAberto',  N'INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataPrevista) VALUES (2, 2, 1, ''2099-01-01'');'),
       -- FOREIGN KEY: filho sem pai
       (N'FK_Livro_Editora',         N'INSERT INTO cadastro.Livro (ISBN, Titulo, EditoraID) VALUES (''9780000000001'', N''Sem editora'', 9999);'),
       (N'FK_LivroAutor_Livro',      N'INSERT INTO cadastro.LivroAutor (LivroID, AutorID) VALUES (9999, 1);'),
       (N'FK_LivroAutor_Autor',      N'INSERT INTO cadastro.LivroAutor (LivroID, AutorID) VALUES (1, 9999);'),
       (N'FK_Exemplar_Livro',        N'INSERT INTO cadastro.Exemplar (LivroID, UnidadeID) VALUES (9999, 1);'),
       (N'FK_Exemplar_Unidade',      N'INSERT INTO cadastro.Exemplar (LivroID, UnidadeID) VALUES (1, 9999);'),
       (N'FK_LeitorTelefone_Leitor', N'INSERT INTO cadastro.LeitorTelefone (LeitorID, Telefone) VALUES (9999, ''3532221111'');'),
       (N'FK_Emprestimo_Leitor',     N'INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataPrevista) VALUES (9999, 4, 1, ''2099-01-01'');'),
       (N'FK_Emprestimo_Exemplar',   N'INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataPrevista) VALUES (1, 9999, 1, ''2099-01-01'');'),
       (N'FK_Emprestimo_Unidade',    N'INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataPrevista) VALUES (1, 4, 9999, ''2099-01-01'');'),
       (N'FK_Multa_Emprestimo',      N'INSERT INTO operacao.Multa (EmprestimoID, Valor) VALUES (9999, 1);'),
       (N'FK_Reserva_Leitor',        N'INSERT INTO operacao.Reserva (LeitorID, LivroID, UnidadeID, DataExpiracao) VALUES (9999, 1, 1, ''2099-01-01'');'),
       (N'FK_Reserva_Livro',         N'INSERT INTO operacao.Reserva (LeitorID, LivroID, UnidadeID, DataExpiracao) VALUES (1, 9999, 1, ''2099-01-01'');'),
       (N'FK_Reserva_Unidade',       N'INSERT INTO operacao.Reserva (LeitorID, LivroID, UnidadeID, DataExpiracao) VALUES (1, 1, 9999, ''2099-01-01'');'),
       -- FOREIGN KEY: excluir pai com filhos (NO ACTION)
       (N'FK_Livro_Editora',         N'DELETE FROM cadastro.Editora WHERE Nome = N''L&PM'';'),
       (N'FK_Emprestimo_Leitor',     N'DELETE FROM cadastro.Leitor WHERE CPF = ''12345678901'';'),
       (N'FK_LivroAutor_Autor',      N'DELETE FROM cadastro.Autor WHERE AutorID = 1;'),
       (N'FK_Emprestimo_Exemplar',   N'DELETE FROM cadastro.Exemplar WHERE ExemplarID = 1;'),
       -- CHECK
       (N'CK_Leitor_CPF',               N'INSERT INTO cadastro.Leitor (CPF, Nome) VALUES (''123456789'', N''CPF curto'');'),
       (N'CK_Leitor_CPF',               N'INSERT INTO cadastro.Leitor (CPF, Nome) VALUES (''1234567890²'', N''CPF com caractere estranho'');'),
       (N'CK_LeitorTelefone_Telefone',  N'INSERT INTO cadastro.LeitorTelefone (LeitorID, Telefone) VALUES (2, ''3222-1111'');'),
       (N'CK_Livro_ISBN',               N'INSERT INTO cadastro.Livro (ISBN, Titulo, EditoraID) VALUES (''978-853591066'', N''ISBN com hifen'', 1);'),
       (N'CK_Exemplar_Situacao',        N'UPDATE cadastro.Exemplar SET Situacao = ''Perdido'' WHERE ExemplarID = 1;'),
       (N'CK_Emprestimo_DataPrevista',  N'INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataEmprestimo, DataPrevista) VALUES (1, 4, 1, ''2026-03-10'', ''2026-03-09'');'),
       (N'CK_Emprestimo_DataDevolucao', N'UPDATE operacao.Emprestimo SET DataDevolucao = ''2026-02-28'' WHERE EmprestimoID = 2;'),
       (N'CK_Multa_Valor',              N'UPDATE operacao.Multa SET Valor = -0.01 WHERE EmprestimoID = 1;'),
       (N'CK_Reserva_DataExpiracao',    N'INSERT INTO operacao.Reserva (LeitorID, LivroID, UnidadeID, DataReserva, DataExpiracao) VALUES (1, 1, 1, ''2026-03-10'', ''2026-03-09'');'),
       (N'CK_Reserva_Situacao',         N'INSERT INTO operacao.Reserva (LeitorID, LivroID, UnidadeID, DataExpiracao, Situacao) VALUES (1, 1, 1, ''2099-01-01'', ''Talvez'');');

DECLARE @TesteID INT = 0,
        @Comando NVARCHAR(1000);

WHILE 1 = 1
BEGIN
	  SELECT TOP 1 
	         @TesteID = TesteID, 
	         @Comando = Comando
	    FROM #Teste 
	   WHERE TesteID > @TesteID
	ORDER BY TesteID;
	
	IF @@ROWCOUNT = 0
		BREAK;

	BEGIN TRY
		BEGIN TRAN;
		EXEC sys.sp_executesql @Comando;
		ROLLBACK;
	END TRY
	BEGIN CATCH
		IF @@TRANCOUNT > 0
			ROLLBACK;

		UPDATE #Teste 
		   SET Erro = ERROR_NUMBER(), 
		       Mensagem = ERROR_MESSAGE()
		 WHERE TesteID = @TesteID;
	END CATCH;
END;

  SELECT CASE WHEN CHARINDEX(Restricao, Mensagem) > 0 
              THEN 'OK'
			  ELSE 'FALHOU' 
			   END AS Resultado,
         Restricao,
         Erro,
         Mensagem,
         Comando
    FROM #Teste
ORDER BY Resultado, TesteID;

-- Confere se alguma constraint ficou sem teste (o resultado precisa vir vazio)
SELECT o.[name] AS ConstraintSemTeste,
       o.[type_desc]
  FROM sys.objects o
 WHERE o.[type] IN ('PK', 'UQ', 'F', 'C')
   AND NOT EXISTS (SELECT 1 
                     FROM #Teste t 
					WHERE t.Restricao = o.[name]);
GO

-- 04.3. Default nao tem como ser violado
-- Aqui ele preenche o que nao foi informado
BEGIN TRAN;
	INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataPrevista)
	     VALUES (2, 4, 1, '2099-01-01');

	SELECT EmprestimoID, 
	       NumeroProtocolo, 
		   DataEmprestimo
	  FROM operacao.Emprestimo
	 WHERE EmprestimoID = SCOPE_IDENTITY();
ROLLBACK;

-- 04.4. Delecao em CASCADE
BEGIN TRAN;
	DECLARE @LeitorID INT = SCOPE_IDENTITY();
	
	INSERT INTO cadastro.Leitor (CPF, Nome)
	     VALUES ('00000000002', N'Leitor sem emprestimo');

	INSERT INTO cadastro.LeitorTelefone (LeitorID, Telefone)
	     VALUES (@LeitorID, '3532220000');
	
	SELECT 'Antes'  AS Momento, 
	       COUNT(*) AS Telefones
	  FROM cadastro.LeitorTelefone
	 WHERE LeitorID = @LeitorID;

	DELETE 
	  FROM cadastro.Leitor 
	 WHERE LeitorID = @LeitorID;
	
	SELECT 'Depois' AS Momento, 
	       COUNT(*) AS Telefones
	  FROM cadastro.LeitorTelefone
	 WHERE LeitorID = @LeitorID;

ROLLBACK;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 05 (IDENTITY vs. SEQUENCE)
------------------------------------------------------------------------------------------------------------------------------------------

-- 05.1. Numeracaoo unica de protocolo. 
-- IDENTITY pertence a UMA tabela
-- SEQUENCE e um objeto a parte, que qualquer tabela pode usar
-- No entanto, a unicidade entre as duas tabelas vem so da SEQUENCE (e.g. se alguem informar o numero a mao, a UNIQUE de cada tabela nao enxerga a outra...)
INSERT INTO operacao.Reserva (LeitorID, LivroID, UnidadeID, DataExpiracao)
     VALUES (2, 2, 1, DATEADD(DAY, 7, CAST(GETDATE() AS DATE)));

   SELECT 'Emprestimo' AS Origem,
          EmprestimoID AS ID,
		  NumeroProtocolo
	 FROM operacao.Emprestimo

UNION ALL
   
   SELECT 'Reserva',
          ReservaID,
		  NumeroProtocolo
	 FROM operacao.Reserva
 ORDER BY NumeroProtocolo;
GO

-- 05.2. Geracao de lacunas apos um rollback
SELECT 'Antes do rollback'                   AS Momento,
       IDENT_CURRENT(N'operacao.Emprestimo') AS UltimaIdentity,
	   CAST(current_value AS INT)            AS UltimaSequence
  FROM sys.sequences
 WHERE [name] = N'SeqProtocolo';

BEGIN TRAN;
	INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataPrevista)
	     VALUES (2, 4, 1, '2099-01-01');

	SELECT 'Dentro da transacao' AS Momento,
	       EmprestimoID,
		   NumeroProtocolo
	  FROM operacao.Emprestimo
	 WHERE EmprestimoID = SCOPE_IDENTITY();
ROLLBACK;

INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataPrevista)
     VALUES (2, 4, 1, '2099-01-01');

SELECT 'Depois do rollback: pulou um de cada' AS Momento,
       EmprestimoID,
	   NumeroProtocolo
  FROM operacao.Emprestimo
 WHERE EmprestimoID = SCOPE_IDENTITY();

-- Aqui e so pra devolver o exemplar 4, pra liberar o teste seguinte
DELETE 
  FROM operacao.Emprestimo
 WHERE EmprestimoID = SCOPE_IDENTITY();
GO

-- 05.3. Trigger de auditoria. INSERT ... SELECT FROM inserted, e nao variaveis: o trigger dispara uma vez por comando, nao uma vez por linha
CREATE OR ALTER TRIGGER operacao.trg_Emprestimo_Auditoria ON operacao.Emprestimo
AFTER INSERT
AS
BEGIN
	SET NOCOUNT ON;

	INSERT INTO auditoria.EmprestimoLog (EmprestimoID, NumeroProtocolo)
	SELECT EmprestimoID, NumeroProtocolo
	  FROM inserted;
END;
GO

INSERT INTO operacao.Emprestimo (LeitorID, ExemplarID, UnidadeID, DataPrevista)
     VALUES (2, 4, 1, '2099-01-01');

SELECT SCOPE_IDENTITY()                      AS [SCOPE_IDENTITY()],
       @@IDENTITY                            AS [@@IDENTITY],
       IDENT_CURRENT(N'operacao.Emprestimo') AS [IDENT_CURRENT()];

  SELECT TOP 1 
         EmprestimoID, 
         NumeroProtocolo
    FROM operacao.Emprestimo
ORDER BY EmprestimoID DESC;

  SELECT TOP 1 
         EmprestimoLogID, 
		 EmprestimoID, 
		 DataHora, 
		 Usuario
    FROM auditoria.EmprestimoLog 
ORDER BY EmprestimoLogID DESC;
GO

-- Remove o emprestimo de teste. O registro de auditoria continua la, e eh esse o objetivo de nao ter FK
DELETE
  FROM operacao.Emprestimo
 WHERE EmprestimoID > 3;
GO

--##################################################################################################################################################--
--##                                                                                                                                              ##--
--##  Diferencas entre SCOPE_IDENTITY(), @@IDENTITY e IDENT_CURRENT():                                                                            ##--
--##                                                                                                                                              ##--
--##  | Funcao            | Sessao | Escopo                                 | Quando usar                                                      |  ##--
--##  |-------------------|--------|----------------------------------------|------------------------------------------------------------------|  ##--
--##  | SCOPE_IDENTITY()  | Atual  | Atual (ignora o que os triggers fazem) | Sempre: Para saber o ID da linha que acabei de inserir           |  ##--
--##  | @@IDENTITY        | Atual  | Qualquer (inclusive triggers)          | Quase nunca: Basta alguem criar um trigger para o codigo quebrar |  ##--
--##  | IDENT_CURRENT()   | Todas  | Qualquer                               | Diagnostico: Com outra sessao inserindo, o valor nao e o seu     |  ##--
--##                                                                                                                                              ##--
--##  Para varias linhas de uma vez, nenhuma das tres resolve                                                                                     ##--
--##                                                                                                                                              ##--
--##################################################################################################################################################--

------------------------------------------------------------------------------------------------------------------------------------------
-- 06 (FKs sem indice)
------------------------------------------------------------------------------------------------------------------------------------------

-- O SQL Server cria indice para PK e UNIQUE, mas nunca para FK
-- UX_Emprestimo_ExemplarAberto comeca por ExemplarID, mas nao conta: eh filtrado, e so enxerga os emprehstimos abertos
  SELECT OBJECT_SCHEMA_NAME(fk.parent_object_id) AS [Schema],
         OBJECT_NAME(fk.parent_object_id)        AS TabelaFilha,
         c.[name]                                AS ColunaFK,
         fk.[name]                               AS FK,
         OBJECT_NAME(fk.referenced_object_id)    AS TabelaPai
    FROM sys.foreign_keys        fk
    JOIN sys.foreign_key_columns fkc ON fkc.constraint_object_id = fk.object_id
    JOIN sys.columns             c   ON  c.object_id = fkc.parent_object_id AND c.column_id = fkc.parent_column_id
   WHERE NOT EXISTS (SELECT 1
                       FROM sys.index_columns ic
                       JOIN sys.indexes       i  ON  i.object_id = ic.object_id AND i.index_id  = ic.index_id
                      WHERE ic.object_id = fkc.parent_object_id
                        AND ic.column_id = fkc.parent_column_id
                        AND ic.key_ordinal = 1
                        AND i.has_filter = 0
                        AND i.is_disabled = 0
                        AND i.is_hypothetical = 0)
ORDER BY [Schema], TabelaFilha, ColunaFK;
GO

CREATE INDEX IX_Livro_EditoraID       ON cadastro.Livro      (EditoraID);
CREATE INDEX IX_LivroAutor_AutorID    ON cadastro.LivroAutor (AutorID);
CREATE INDEX IX_Exemplar_LivroID      ON cadastro.Exemplar   (LivroID);
CREATE INDEX IX_Exemplar_UnidadeID    ON cadastro.Exemplar   (UnidadeID);
CREATE INDEX IX_Emprestimo_LeitorID   ON operacao.Emprestimo (LeitorID);
CREATE INDEX IX_Emprestimo_ExemplarID ON operacao.Emprestimo (ExemplarID);
CREATE INDEX IX_Emprestimo_UnidadeID  ON operacao.Emprestimo (UnidadeID);
CREATE INDEX IX_Reserva_LeitorID      ON operacao.Reserva    (LeitorID);
CREATE INDEX IX_Reserva_LivroID       ON operacao.Reserva    (LivroID);
CREATE INDEX IX_Reserva_UnidadeID     ON operacao.Reserva    (UnidadeID);
GO

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  Por que isso importa para o DELETE na tabela pai?                                                                                                   ##--
--##                                                                                                                                                      ##--
--##  - Antes de excluir um leitor, o SQL Server precisa provar que nenhum emprestimo aponta para ele. Com indice em Emprestimo.LeitorID, eh uma          ##--
--##    busca de poucas paginas. Sem indice, ele le a tabela de emprestimos inteira, e de novo a cada DELETE que a aplicacao mandar;                      ##--
--##                                                                                                                                                      ##--
--##  - Essa leitura segura bloqueios! Um DELETE de uma linha no pai pode parar as gravacoes no filho, e eh uma causa classica de deadlock;               ##--
--##                                                                                                                                                      ##--
--##  - O mesmo indice acelera os JOINs entre pai e filho e o CASCADE.                                                                                    ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--

------------------------------------------------------------------------------------------------------------------------------------------
-- 07 (Tabela temporal)
------------------------------------------------------------------------------------------------------------------------------------------

-- 07.1 - Transformando cadastro.Leitor em uma system-versioned temporal table
-- (Nome bonito pra dizer que vai gravar o historico de todas as alteracoes na tabela...)
ALTER TABLE cadastro.Leitor ADD
	ValidoDe  DATETIME2(3) GENERATED ALWAYS AS ROW START HIDDEN NOT NULL CONSTRAINT DF_Leitor_ValidoDe  DEFAULT ('2020-01-01 00:00:00.000'),
	ValidoAte DATETIME2(3) GENERATED ALWAYS AS ROW END   HIDDEN NOT NULL CONSTRAINT DF_Leitor_ValidoAte DEFAULT ('9999-12-31 23:59:59.999'),
	PERIOD FOR SYSTEM_TIME (ValidoDe, ValidoAte);
GO

-- O historico fica no schema auditoria.*
-- Se nao informar HISTORY_TABLE, o nome vira MSSQL_TemporalHistoryFor_<object_id> (Enfim, um nome aleatorio do SQL Server...)
ALTER TABLE cadastro.Leitor SET (SYSTEM_VERSIONING = ON (HISTORY_TABLE = auditoria.LeitorHistorico, DATA_CONSISTENCY_CHECK = ON));
GO

-- 07.2 - Tres mudancas de endereco
DECLARE @Antes DATETIME2(3) = SYSUTCDATETIME(),
        @Meio  DATETIME2(3);

WAITFOR DELAY '00:00:01';

UPDATE cadastro.Leitor
   SET Endereco = N'Rua dos Bobos, 0 - Centro'
 WHERE CPF = '12345678901';

WAITFOR DELAY '00:00:01';

UPDATE cadastro.Leitor
   SET Endereco = N'Praca da Bananeira, 5 - Centro'
 WHERE CPF = '12345678901';

WAITFOR DELAY '00:00:01';

SET @Meio = SYSUTCDATETIME();
WAITFOR DELAY '00:00:01';

UPDATE cadastro.Leitor
   SET Endereco = N'Avenida do Contorno do Sul do Norte, 700'
 WHERE CPF = '12345678901';

-- Usando For SYSTEM_TIME AS OF: Mostra a linha como ela era naquele instante
   SELECT 'Antes das mudancas' AS Momento, 
          Nome, 
	      Endereco, 
	      ValidoDe, 
	      ValidoAte 
     FROM cadastro.Leitor FOR SYSTEM_TIME AS OF @Antes 
    WHERE CPF = '12345678901'

UNION ALL

   SELECT 'Depois da segunda',
          Nome, 
		  Endereco, 
		  ValidoDe, 
		  ValidoAte
	 FROM cadastro.Leitor FOR SYSTEM_TIME AS OF @Meio
	WHERE CPF = '12345678901'

UNION ALL

   SELECT 'Agora',
          Nome, 
		  Endereco, 
		  ValidoDe, 
		  ValidoAte
	 FROM cadastro.Leitor
	WHERE CPF = '12345678901';

-- Usando FOR SYSTEM_TIME ALL: Todas as versoes, atual e historicas (4 linhas: a original e as 3 mudancas)
-- Aqui, o AT TIME ZONE converte o UTC para o horario de Brasilia
  SELECT Nome,
         Endereco,
         ValidoDe,
         ValidoAte,
         ValidoDe AT TIME ZONE 'UTC' AT TIME ZONE 'E. South America Standard Time' AS HorarioDeBrasilia
    FROM cadastro.Leitor FOR SYSTEM_TIME ALL
   WHERE CPF = '12345678901'
ORDER BY ValidoDe;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 08 (Colunas calculadas)
------------------------------------------------------------------------------------------------------------------------------------------

-- Criacao de uma coluna calculada DiasAtraso
ALTER TABLE operacao.Emprestimo ADD DiasAtraso AS (DATEDIFF(DAY, DataPrevista, DataDevolucao)) PERSISTED;
GO

SELECT EmprestimoID, 
       DataPrevista, 
	   DataDevolucao, 
	   DiasAtraso
  FROM operacao.Emprestimo;

SELECT COLUMNPROPERTY(OBJECT_ID(N'operacao.Emprestimo'), N'DiasAtraso', 'IsDeterministic') AS Deterministica,
       COLUMNPROPERTY(OBJECT_ID(N'operacao.Emprestimo'), N'DiasAtraso', 'IsIndexable')     AS Indexavel;
GO

-- Para os livros que ainda nao devolvidos, a conta usaria a data de hoje, gerando erro
ALTER TABLE operacao.Emprestimo ADD DiasAtrasoHoje AS (DATEDIFF(DAY, DataPrevista, ISNULL(DataDevolucao, CAST(GETDATE() AS DATE)))) PERSISTED;
GO

-- Sem PERSISTED ela eh aceita, porque eh recalculada a cada leitura. Mas nao pode ser indexada
BEGIN TRAN;
	ALTER TABLE operacao.Emprestimo ADD DiasAtrasoHoje AS (DATEDIFF(DAY, DataPrevista, ISNULL(DataDevolucao, CAST(GETDATE() AS DATE))));

	-- EXEC: o lote foi compilado antes de a coluna existir
	EXEC (N'SELECT EmprestimoID, DataDevolucao, DiasAtraso, DiasAtrasoHoje FROM operacao.Emprestimo;
	        SELECT COLUMNPROPERTY(OBJECT_ID(N''operacao.Emprestimo''), N''DiasAtrasoHoje'', ''IsDeterministic'') AS Deterministica,
	               COLUMNPROPERTY(OBJECT_ID(N''operacao.Emprestimo''), N''DiasAtrasoHoje'', ''IsIndexable'')     AS Indexavel;');
ROLLBACK;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 10 (Dicionario de dados gerado pelo catalogo)
------------------------------------------------------------------------------------------------------------------------------------------

DECLARE @Descricao TABLE
(
	ID        INT IDENTITY(1,1) PRIMARY KEY,
	Esquema   SYSNAME NOT NULL,
	Tabela    SYSNAME NOT NULL,
	Coluna    SYSNAME NULL,
	Descricao NVARCHAR(1000) NOT NULL
);

INSERT INTO @Descricao (Esquema, Tabela, Coluna, Descricao)
VALUES (N'cadastro',  N'Unidade',        NULL,               N'Unidades (filiais) da rede de bibliotecas'),
       (N'cadastro',  N'Unidade',        N'UnidadeID',       N'Identificador da unidade'),
       (N'cadastro',  N'Unidade',        N'Nome',            N'Nome da unidade, unico na rede'),
       (N'cadastro',  N'Editora',        NULL,               N'Editoras dos livros do acervo'),
       (N'cadastro',  N'Editora',        N'EditoraID',       N'Identificador da editora'),
       (N'cadastro',  N'Editora',        N'Nome',            N'Nome da editora, unico'),
       (N'cadastro',  N'Editora',        N'Cidade',          N'Cidade-sede da editora'),
       (N'cadastro',  N'Autor',          NULL,               N'Autores. Homônimos sao permitidos'),
       (N'cadastro',  N'Autor',          N'AutorID',         N'Identificador do autor'),
       (N'cadastro',  N'Autor',          N'Nome',            N'Nome do autor'),
       (N'cadastro',  N'Livro',          NULL,               N'Titulos do acervo. Cada copia fisica fica em cadastro.Exemplar'),
       (N'cadastro',  N'Livro',          N'LivroID',         N'Identificador do livro'),
       (N'cadastro',  N'Livro',          N'ISBN',            N'ISBN-13, so digitos, sem hifens'),
       (N'cadastro',  N'Livro',          N'Titulo',          N'Titulo do livro'),
       (N'cadastro',  N'Livro',          N'EditoraID',       N'Editora que publicou o livro'),
       (N'cadastro',  N'LivroAutor',     NULL,               N'Associacao N:N entre livros e autores'),
       (N'cadastro',  N'LivroAutor',     N'LivroID',         N'Livro'),
       (N'cadastro',  N'LivroAutor',     N'AutorID',         N'Autor do livro'),
       (N'cadastro',  N'Exemplar',       NULL,               N'Copias fisicas dos livros. eh o exemplar que eh emprestado, nao o titulo'),
       (N'cadastro',  N'Exemplar',       N'ExemplarID',      N'Identificador do exemplar (numero de tombo)'),
       (N'cadastro',  N'Exemplar',       N'LivroID',         N'Livro de que este exemplar eh copia'),
       (N'cadastro',  N'Exemplar',       N'UnidadeID',       N'Unidade onde o exemplar fica hoje'),
       (N'cadastro',  N'Exemplar',       N'Situacao',        N'Disponivel, Emprestado, Reservado, Manutencao ou Extraviado'),
       (N'cadastro',  N'Leitor',         NULL,               N'Leitores cadastrados. Tabela temporal: o historico fica em auditoria.LeitorHistorico'),
       (N'cadastro',  N'Leitor',         N'LeitorID',        N'Identificador do leitor'),
       (N'cadastro',  N'Leitor',         N'CPF',             N'CPF, so digitos, com zeros à esquerda. Dado pessoal (LGPD)'),
       (N'cadastro',  N'Leitor',         N'Nome',            N'Nome completo. Dado pessoal (LGPD)'),
       (N'cadastro',  N'Leitor',         N'Endereco',        N'Endereco atual. Dado pessoal (LGPD)'),
       (N'cadastro',  N'Leitor',         N'ValidoDe',        N'Inicio da validade desta versao da linha, em UTC'),
       (N'cadastro',  N'Leitor',         N'ValidoAte',       N'Fim da validade desta versao da linha, em UTC'),
       (N'cadastro',  N'LeitorTelefone', NULL,               N'Telefones dos leitores, um por linha'),
       (N'cadastro',  N'LeitorTelefone', N'LeitorID',        N'Dono do telefone'),
       (N'cadastro',  N'LeitorTelefone', N'Telefone',        N'DDD + numero, so digitos (10 ou 11)'),
       (N'operacao',  N'Emprestimo',     NULL,               N'Emprehstimos de exemplares'),
       (N'operacao',  N'Emprestimo',     N'EmprestimoID',    N'Identificador do emprehstimo'),
       (N'operacao',  N'Emprestimo',     N'NumeroProtocolo', N'Protocolo entregue ao leitor. Numeracao compartilhada com as reservas (operacao.SeqProtocolo)'),
       (N'operacao',  N'Emprestimo',     N'LeitorID',        N'Leitor que retirou o exemplar'),
       (N'operacao',  N'Emprestimo',     N'ExemplarID',      N'Exemplar emprestado'),
       (N'operacao',  N'Emprestimo',     N'UnidadeID',       N'Unidade onde a retirada aconteceu. Nao muda se o exemplar for transferido'),
       (N'operacao',  N'Emprestimo',     N'DataEmprestimo',  N'Data da retirada'),
       (N'operacao',  N'Emprestimo',     N'DataPrevista',    N'Data limite para devolucao'),
       (N'operacao',  N'Emprestimo',     N'DataDevolucao',   N'Data da devolucao. NULL = ainda emprestado'),
       (N'operacao',  N'Emprestimo',     N'DiasAtraso',      N'Dias entre a data prevista e a devolucao. Negativo = devolvido antes do prazo'),
       (N'operacao',  N'Multa',          NULL,               N'Multas por atraso. So existe linha quando ha multa'),
       (N'operacao',  N'Multa',          N'EmprestimoID',    N'Emprehstimo que gerou a multa'),
       (N'operacao',  N'Multa',          N'Valor',           N'Valor cobrado, em reais'),
       (N'operacao',  N'Multa',          N'DataPagamento',   N'Data do pagamento. NULL = em aberto'),
       (N'operacao',  N'Reserva',        NULL,               N'Reservas de titulos, atendidas por qualquer exemplar disponivel'),
       (N'operacao',  N'Reserva',        N'ReservaID',       N'Identificador da reserva'),
       (N'operacao',  N'Reserva',        N'NumeroProtocolo', N'Protocolo entregue ao leitor. Numeracao compartilhada com os emprehstimos (operacao.SeqProtocolo)'),
       (N'operacao',  N'Reserva',        N'LeitorID',        N'Leitor que fez a reserva'),
       (N'operacao',  N'Reserva',        N'LivroID',         N'Titulo reservado'),
       (N'operacao',  N'Reserva',        N'UnidadeID',       N'Unidade onde o leitor vai retirar'),
       (N'operacao',  N'Reserva',        N'DataReserva',     N'Data da reserva'),
       (N'operacao',  N'Reserva',        N'DataExpiracao',   N'ultimo dia de validade da reserva'),
       (N'operacao',  N'Reserva',        N'Situacao',        N'Ativa, Atendida, Cancelada ou Expirada'),
       (N'auditoria', N'EmprestimoLog',  NULL,               N'Registro de cada emprehstimo criado, gravado por trigger. Sem FK de proposito'),
       (N'auditoria', N'EmprestimoLog',  N'EmprestimoLogID', N'Identificador do registro'),
       (N'auditoria', N'EmprestimoLog',  N'EmprestimoID',    N'Emprehstimo criado. Pode ja ter sido excluido'),
       (N'auditoria', N'EmprestimoLog',  N'NumeroProtocolo', N'Protocolo do emprehstimo'),
       (N'auditoria', N'EmprestimoLog',  N'DataHora',        N'Instante da gravacao, no horario do servidor'),
       (N'auditoria', N'EmprestimoLog',  N'Usuario',         N'Login que fez a gravacao');

DECLARE @Esquema    SYSNAME,
        @Tabela     SYSNAME,
        @Coluna     SYSNAME,
        @Texto      NVARCHAR(1000),
        @TipoColuna VARCHAR(128);

DECLARE cDescricao CURSOR LOCAL FAST_FORWARD FOR
  SELECT Esquema, 
         Tabela, 
		 Coluna, 
		 Descricao
    FROM @Descricao
ORDER BY ID;

OPEN cDescricao;
FETCH NEXT FROM cDescricao INTO @Esquema, @Tabela, @Coluna, @Texto;

WHILE @@FETCH_STATUS = 0
BEGIN
	SET @TipoColuna = CASE WHEN @Coluna IS NOT NULL THEN 'COLUMN' END;

	-- sp_addextendedproperty da erro se a propriedade ja existir, por isso o bloco escolhe entre incluir e atualizar e pode ser rodado de novo
	IF EXISTS (SELECT 1 FROM sys.fn_listextendedproperty(N'MS_Description', 'SCHEMA', @Esquema, 'TABLE', @Tabela, @TipoColuna, @Coluna))
		EXEC sys.sp_updateextendedproperty N'MS_Description', @Texto, 'SCHEMA', @Esquema, 'TABLE', @Tabela, @TipoColuna, @Coluna;
	ELSE
		EXEC sys.sp_addextendedproperty    N'MS_Description', @Texto, 'SCHEMA', @Esquema, 'TABLE', @Tabela, @TipoColuna, @Coluna;

	FETCH NEXT FROM cDescricao INTO @Esquema, @Tabela, @Coluna, @Texto;
END;

CLOSE cDescricao;
DEALLOCATE cDescricao;
GO

-- 10.2. O dicionario temporal_type = 1 eh a tabela de historico, que repete as colunas no schema cadastro.Leitor
   SELECT SCHEMA_NAME(t.[schema_id])                                                                         AS [Schema],
          t.[name]                                                                                           AS Tabela,
          c.column_id                                                                                        AS Ordem,
          c.[name]                                                                                           AS Coluna,
          ty.[name]                                                                                          AS Tipo,
          CASE WHEN ty.[name] IN (N'nchar', N'nvarchar', N'sysname')
                    THEN CASE c.max_length WHEN -1 THEN 'MAX' ELSE CAST(c.max_length / 2 AS VARCHAR(10)) END
               WHEN ty.[name] IN (N'char', N'varchar', N'binary', N'varbinary')
                    THEN CASE c.max_length WHEN -1 THEN 'MAX' ELSE CAST(c.max_length AS VARCHAR(10)) END
               WHEN ty.[name] IN (N'decimal', N'numeric')
                    THEN CONCAT(c.[precision], ',', c.scale)
               WHEN ty.[name] IN (N'datetime2', N'time', N'datetimeoffset')
                    THEN CAST(c.scale AS VARCHAR(10))
           END                                                                                               AS Tamanho,
          c.max_length                                                                                       AS Bytes,
          CASE c.is_nullable WHEN 1 THEN 'NULL' ELSE 'NOT NULL' END                                          AS Nulidade,
          COALESCE(dc.[definition],
                   CASE WHEN c.is_identity = 1 THEN N'IDENTITY' END,
                   N'AS ' + cc.[definition] + CASE WHEN cc.is_persisted = 1 THEN N' PERSISTED' ELSE N'' END) AS DefaultOuCalculo,
          CAST(ep.[value] AS NVARCHAR(1000))                                                                 AS Descricao,
          CAST(et.[value] AS NVARCHAR(1000))                                                                 AS DescricaoTabela
     FROM sys.tables              t
     JOIN sys.columns             c  ON c.object_id = t.object_id
     JOIN sys.types               ty ON ty.user_type_id = c.user_type_id
LEFT JOIN sys.default_constraints dc ON dc.object_id = c.default_object_id
LEFT JOIN sys.computed_columns    cc ON  cc.object_id = c.object_id AND cc.column_id = c.column_id
LEFT JOIN sys.extended_properties ep ON  ep.class = 1 AND ep.major_id = c.object_id AND ep.minor_id = c.column_id AND ep.[name] = N'MS_Description'
LEFT JOIN sys.extended_properties et ON  et.class = 1 AND et.major_id = t.object_id AND et.minor_id = 0 AND et.[name] = N'MS_Description'
    WHERE t.is_ms_shipped  = 0
      AND t.temporal_type <> 1
 ORDER BY [Schema], Tabela, Ordem;

-- Colunas sem descricao (o resultado precisa vir vazio)
SELECT OBJECT_SCHEMA_NAME(c.object_id) AS [Schema], 
       OBJECT_NAME(c.object_id)        AS Tabela, 
	   c.[name]                        AS ColunaSemDescricao
  FROM sys.columns c
  JOIN sys.tables  t ON t.object_id = c.object_id
 WHERE t.is_ms_shipped  = 0
   AND t.temporal_type <> 1
   AND NOT EXISTS (SELECT 1
                     FROM sys.extended_properties ep
                    WHERE ep.class = 1
                      AND ep.major_id = c.object_id
                      AND ep.minor_id = c.column_id
                      AND ep.[name] = N'MS_Description');
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 11 (Carga volumosa set-based)
-- Eh aqui que a brincadeira fica (ainda) seria...
------------------------------------------------------------------------------------------------------------------------------------------

-- A carga nao pode rodar duas vezes. Se os emprestimos ja estiverem la, esta secao inteira eh pulada
IF (SELECT COUNT(*) FROM operacao.Emprestimo) > 1000
BEGIN
	RAISERROR(N'A carga ja foi feita. Para repetir, recomece pela secao 02.', 16, 1);
	SET NOEXEC ON;
END;
GO

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  Como os dados sao gerados:                                                                                                                          ##--
--##                                                                                                                                                      ##--
--##  - GENERATE_SERIES produz os numeros, e cada numero vira uma linha. Nenhum laco, nenhum cursor                                                       ##--
--##                                                                                                                                                      ##--
--##  - O "sorteio" dos dados eh um HASHBYTES do proprio numero, e nao um NEWID() ou RAND().                                                              ##--
--##    Parece aleatorio, mas eh reproduzivel: toda execucao gera os mesmos sorteios                                                                      ##--
--##    Um MD5 tem 16 bytes, ou seja, quatro numeros independentes de 4 bytes. O "& 2147483647" zera o bit de sinal                                       ##--
--##                                                                                                                                                      ##--
--##  - Emprestimos: 100 mil exemplares x 20 emprehstimos cada = 2 milhoes. O periodo eh dividido em janelas, uma por emprehstimo do exemplar,               ##--
--##    e cada emprehstimo comeca e termina dentro da sua. Assim, o mesmo exemplar nunca esta em dois lugares ao mesmo tempo                               ##--
--##    A "Fase" desloca as janelas de cada exemplar, para as retiradas se espalharem por todos os dias                                                   ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--

-- Cada etapa grava a hora e o log usado, e as diferencas sao calculadas no fim
DROP TABLE IF EXISTS #Carga;
CREATE TABLE #Carga
(
	CargaID INT IDENTITY(1,1) PRIMARY KEY,
	Etapa   NVARCHAR(100) NOT NULL,
	Linhas  BIGINT        NULL,
	Momento DATETIME2(3)  NOT NULL DEFAULT (SYSDATETIME()),
	LogMB   DECIMAL(12,2) NOT NULL
);

INSERT INTO #Carga (Etapa, LogMB)
SELECT N'Inicio', 
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- 11.1. Cadastros
INSERT INTO cadastro.Unidade (Nome) VALUES (N'Jardim Amehrica'), (N'Vila Nova'), (N'Estacao');

INSERT INTO cadastro.Editora (Nome, Cidade)
SELECT CONCAT(N'Editora ', FORMAT(g.value, '000')),
       CHOOSE(1 + g.[value] % 6, N'Sao Paulo', N'Rio de Janeiro', N'Belo Horizonte', N'Porto Alegre', N'Curitiba', N'Recife')
  FROM GENERATE_SERIES(1, 200) g;

DROP TABLE IF EXISTS #Prenome, #Sobrenome;
CREATE TABLE #Prenome
(
	n    INT PRIMARY KEY, 
	Nome NVARCHAR(30)
);

CREATE TABLE #Sobrenome
(
	n    INT PRIMARY KEY, 
	Nome NVARCHAR(30)
);

INSERT INTO #Prenome (n, Nome)
VALUES (0, N'Ana'), (1, N'Bruno'), (2, N'Carla'), (3, N'Diego'), (4, N'Eduarda'), (5, N'Felipe'), (6, N'Gabriela'), (7, N'Henrique'), (8, N'Isabela'), (9, N'Joao'),
       (10, N'Karina'), (11, N'Luis'), (12, N'Marcia'), (13, N'Nehlson'), (14, N'Olivia'), (15, N'Paulo'), (16, N'Renata'), (17, N'Sehrgio'), (18, N'Tânia'), (19, N'Vinicius');

INSERT INTO #Sobrenome (n, Nome)
VALUES (0, N'Almeida'), (1, N'Barbosa'), (2, N'Cardoso'), (3, N'Dias'), (4, N'Esteves'), (5, N'Ferreira'), (6, N'Goncalves'), (7, N'Holanda'), (8, N'Inacio'), (9, N'Junqueira'),
       (10, N'Leite'), (11, N'Magalhaes'), (12, N'Nogueira'), (13, N'Oliveira'), (14, N'Pereira'), (15, N'Queiroz'), (16, N'Ribeiro'), (17, N'Sant''Anna'), (18, N'Teixeira'), 
	   (19, N'Vasconcelos');

INSERT INTO cadastro.Autor (Nome)
SELECT CONCAT(p.Nome, N' ', s1.Nome, N' ', s2.Nome)
  FROM GENERATE_SERIES(0, 4999) g
  JOIN #Prenome                 p  ON p.n  = g.[value] % 20
  JOIN #Sobrenome               s1 ON s1.n = g.[value] / 20  % 20
  JOIN #Sobrenome               s2 ON s2.n = (g.[value] / 400 + 7) % 20;

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Unidades, editoras e autores', 
       3 + 200 + @@ROWCOUNT, 
	   used_log_space_in_bytes / 1048576.0 
  FROM sys.dm_db_log_space_usage;
GO

-- CPFs ficticios, a partir de 90000000001. Os nomes se repetem de proposito, mas eh o CPF que separa os homonimos
INSERT INTO cadastro.Leitor (CPF, Nome, Endereco)
SELECT CAST(90000000000 + g.[value] AS CHAR(11)),
       CONCAT(p.Nome, N' ', s1.Nome, N' ', s2.Nome),
       CONCAT(N'Rua ', s2.Nome, N', ', 1 + g.[value] % 1999, N' - ', CHOOSE(1 + g.[value] % 5, N'Centro', N'Bairro Alto', N'Jardim Amehrica', N'Vila Nova', N'Estacao'))
  FROM GENERATE_SERIES(1, 50000) g
  JOIN #Prenome                  p  ON p.n  = g.[value] % 20
  JOIN #Sobrenome                s1 ON s1.n = g.[value] / 20  % 20
  JOIN #Sobrenome                s2 ON s2.n = g.[value] / 400 % 20;

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Leitores', 
       @@ROWCOUNT,
	   used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

-- Todos tem celular, e adotei que 1 em cada 3 pessoas tem tambem telefone fixo
INSERT INTO cadastro.LeitorTelefone (LeitorID, Telefone)
   SELECT l.LeitorID,
          CONCAT('359', RIGHT(l.CPF, 8))
     FROM cadastro.Leitor l
    WHERE l.CPF > '90000000000' AND l.CPF <= '90000050000'

UNION ALL
   SELECT l.LeitorID, 
          CONCAT('353', RIGHT(l.CPF, 7))
     FROM cadastro.Leitor l
    WHERE l.CPF > '90000000000' AND l.CPF <= '90000050000'
      AND l.LeitorID % 3 = 0;

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Telefones',
       @@ROWCOUNT,
	   used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- 10 prefixos x 20 temas x 100 volumes = 20 mil titulos diferentes
DECLARE @QtdEditora INT = (SELECT COUNT(*) FROM cadastro.Editora),
        @QtdAutor   INT = (SELECT COUNT(*) FROM cadastro.Autor);

INSERT INTO cadastro.Livro (ISBN, Titulo, EditoraID)
SELECT CAST(9780000000000 + g.value AS CHAR(13)),
       CONCAT(CHOOSE(1 + g.[value] % 10, N'Introducao à', N'Historia da', N'Fundamentos da', N'Manual de', N'Ensaios sobre', N'Guia pratico de', N'O essencial da',
                                       N'Dicionario de', N'Crônicas da', N'Topicos avancados de'), N' ',
              CHOOSE(1 + g.[value] / 10 % 20, N'Astronomia', N'Botânica', N'Culinaria', N'Danca', N'Economia', N'Filosofia', N'Geografia', N'Arquitetura', N'Informatica', N'Jardinagem',
                                            N'Literatura', N'Matematica', N'Navegacao', N'optica', N'Psicologia', N'Quimica', N'Robotica', N'Sociologia', N'Tecnologia', N'Zoologia'),
              N' - volume ', g.[value] / 200 + 1),
       ed.EditoraID
  FROM GENERATE_SERIES(0, 19999) g
  JOIN (SELECT ROW_NUMBER() OVER (ORDER BY EditoraID) AS n, 
               EditoraID 
		  FROM cadastro.Editora) ed ON ed.n = 1 + g.[value] * 7 % @QtdEditora;

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Livros',
       @@ROWCOUNT,
	   used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

-- Um autor por livro, e 1 em cada 4 livros com um coautor
-- O ROW_NUMBER existe porque os IDs tem lacunas
INSERT INTO cadastro.LivroAutor (LivroID, AutorID)
     SELECT l.LivroID, a.AutorID
       FROM (SELECT ROW_NUMBER() OVER (ORDER BY lv.LivroID) AS n, 
	                lv.LivroID
               FROM cadastro.Livro lv
              WHERE NOT EXISTS (SELECT 1 
			                      FROM cadastro.LivroAutor la 
								 WHERE la.LivroID = lv.LivroID)) l
 CROSS JOIN (VALUES (1), (2)) o (Ordem)
       JOIN (SELECT ROW_NUMBER() OVER (ORDER BY AutorID) AS n, AutorID FROM cadastro.Autor) a ON a.n = 1 + (l.n * 7 + o.Ordem * 1013) % @QtdAutor
      WHERE o.Ordem = 1
         OR l.n % 4 = 0;

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Autores dos livros',
       @@ROWCOUNT,
	   used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- 5 exemplares de cada livro, sorteados entre as unidades
INSERT INTO cadastro.Exemplar (LivroID, UnidadeID)
     SELECT l.LivroID, u.UnidadeID
       FROM cadastro.Livro        l
 CROSS JOIN GENERATE_SERIES(1, 5) g
       JOIN (SELECT ROW_NUMBER() OVER (ORDER BY UnidadeID) AS n, UnidadeID FROM cadastro.Unidade) u
         ON u.n = 1 + (CAST(SUBSTRING(HASHBYTES('MD5', CONCAT('exemplar', l.LivroID, '-', g.value)), 1, 4) AS INT) & 2147483647) % 5;

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Exemplares',
       @@ROWCOUNT,
	   used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- 11.2. Emprestimos
-- A auditoria registra o que os usuarios fazem, nao a carga inicial. Com o trigger ligado, seriam mais 2 milhoes de linhas em EmprestimoLog
DISABLE TRIGGER operacao.trg_Emprestimo_Auditoria ON operacao.Emprestimo;

-- Indices desligados antes e reconstruidos depois, porque eh beeeem mais barato ordenar 2 milhoes de chaves uma vez, do que inserir uma por uma
ALTER INDEX IX_Emprestimo_LeitorID       ON operacao.Emprestimo DISABLE;
ALTER INDEX IX_Emprestimo_ExemplarID     ON operacao.Emprestimo DISABLE;
ALTER INDEX IX_Emprestimo_UnidadeID      ON operacao.Emprestimo DISABLE;
ALTER INDEX UX_Emprestimo_ExemplarAberto ON operacao.Emprestimo DISABLE;
GO

-- O fim do periodo eh a data de hoje (limitada a 2026), para nao existir emprestimo no futuro
DECLARE @Inicio      DATE = '2020-01-01',
        @Fim         DATE = LEAST(CAST(GETDATE() AS DATE), CAST('2026-12-31' AS DATE)),
        @PorExemplar INT = 20,
        @QtdLeitor   INT;

-- Uma janela a mais do que o necessario, para sobrar espaco para o deslocamento da Fase
DECLARE @Janela INT = DATEDIFF(DAY, @Inicio, @Fim) / (@PorExemplar + 1);

DROP TABLE IF EXISTS #Leitor, #Exemplar;
CREATE TABLE #Leitor   
(
	n        INT PRIMARY KEY, 
	LeitorID INT NOT NULL
);

CREATE TABLE #Exemplar
(
	n          INT PRIMARY KEY, 
	ExemplarID INT NOT NULL, 
	UnidadeID  SMALLINT NOT NULL, 
	Fase       INT NOT NULL
);

INSERT INTO #Leitor (n, LeitorID)
SELECT ROW_NUMBER() OVER (ORDER BY LeitorID), 
       LeitorID
  FROM cadastro.Leitor;

SET @QtdLeitor = @@ROWCOUNT;

INSERT INTO #Exemplar (n, ExemplarID, UnidadeID, Fase)
SELECT ROW_NUMBER() OVER (ORDER BY x.ExemplarID),
       x.ExemplarID,
       x.UnidadeID,
       (CAST(SUBSTRING(HASHBYTES('MD5', CONCAT('fase', x.ExemplarID)), 1, 4) AS INT) & 2147483647) % @Janela
  FROM cadastro.Exemplar x
 WHERE NOT EXISTS (SELECT 1 
                     FROM operacao.Emprestimo e 
					WHERE e.ExemplarID = x.ExemplarID);

WITH Sorteio AS
(
	    SELECT x.ExemplarID,
	           x.UnidadeID,
	           x.Fase,
	           s.[value]                                           AS Ordem,
	           CAST(SUBSTRING(h.Bytes,  1, 4) AS INT) & 2147483647 AS R1,
	           CAST(SUBSTRING(h.Bytes,  5, 4) AS INT) & 2147483647 AS R2,
	           CAST(SUBSTRING(h.Bytes,  9, 4) AS INT) & 2147483647 AS R3,
	           CAST(SUBSTRING(h.Bytes, 13, 4) AS INT) & 2147483647 AS R4
	      FROM #Exemplar                          x
	CROSS JOIN GENERATE_SERIES(0, @PorExemplar - 1) s
   CROSS APPLY (SELECT HASHBYTES('MD5', CONCAT(x.n, '-', s.value)) AS Bytes) h
),
Tipo AS
(
	-- Aberto: so o ultimo emprestimo de cada exemplar pode estar aberto, e 60% de 100 mil equivale a 3% de 2 milhoes
	-- Atrasado: 10% do total. Duracao em dias: 1 a 14 no prazo, 15 a 44 com atraso
	     SELECT ExemplarID, 
		        UnidadeID, 
				Fase, 
				Ordem, 
				R2, 
				R4,
	            t.Aberto,
	            CASE WHEN t.Aberto = 1    THEN NULL
	                 WHEN R1 % 1000 < 103 THEN 15 + R3 % 30
	                 ELSE 1 + R3 % 14
	               END AS Duracao
	       FROM Sorteio
	CROSS APPLY (SELECT CASE WHEN Ordem = @PorExemplar - 1 AND R1 % 1000 < 600 THEN 1 ELSE 0 END AS Aberto) t
),
Datas AS
(
	-- Abertos comecaram nos ultimos 28 dias: cerca de metade ja passou do prazo
	SELECT ExemplarID, 
	       UnidadeID, 
		   R4, 
		   Duracao,
	       CASE WHEN Aberto = 1 THEN DATEADD(DAY, -(R2 % 28), @Fim)
	            ELSE DATEADD(DAY, Ordem * @Janela + Fase + R2 % (@Janela - Duracao), @Inicio)
	          END AS DataEmprestimo
	  FROM Tipo
)
INSERT INTO operacao.Emprestimo (NumeroProtocolo, LeitorID, ExemplarID, UnidadeID, DataEmprestimo, DataPrevista, DataDevolucao)
  SELECT NEXT VALUE FOR operacao.SeqProtocolo OVER (ORDER BY d.DataEmprestimo, d.ExemplarID),
         l.LeitorID,
         d.ExemplarID,
         d.UnidadeID,
         d.DataEmprestimo,
         DATEADD(DAY, 14, d.DataEmprestimo),
         DATEADD(DAY, d.Duracao, d.DataEmprestimo)
    FROM Datas   d
    JOIN #Leitor l ON l.n = 1 + d.R4 % @QtdLeitor
ORDER BY d.DataEmprestimo, d.ExemplarID;

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Emprehstimos (INSERT)',
       @@ROWCOUNT,
	   used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- O rebuild do indice unico filtrado tambem valida a regra: se algum exemplar tivesse dois emprestimos abertos, ele falharia aqui
ALTER INDEX IX_Emprestimo_LeitorID       ON operacao.Emprestimo REBUILD;
ALTER INDEX IX_Emprestimo_ExemplarID     ON operacao.Emprestimo REBUILD;
ALTER INDEX IX_Emprestimo_UnidadeID      ON operacao.Emprestimo REBUILD;
ALTER INDEX UX_Emprestimo_ExemplarAberto ON operacao.Emprestimo REBUILD;

INSERT INTO #Carga (Etapa, LogMB)
SELECT N'Emprehstimos (rebuild dos indices)',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- Em um lote separado, mesmo que a carga falhe, a auditoria volta a funcionar
ENABLE TRIGGER operacao.trg_Emprestimo_Auditoria ON operacao.Emprestimo;
GO

-- Vamos considerar uma multa de R$ 1,50 por dia, e que 4 em cada 5 pagam no dia da devolucao
INSERT INTO operacao.Multa (EmprestimoID, Valor, DataPagamento)
SELECT e.EmprestimoID,
       e.DiasAtraso * 1.50,
       CASE WHEN e.EmprestimoID % 5 > 0 THEN e.DataDevolucao END
  FROM operacao.Emprestimo e
 WHERE e.DiasAtraso > 0
   AND NOT EXISTS (SELECT 1 
                     FROM operacao.Multa m 
					WHERE m.EmprestimoID = e.EmprestimoID);

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Multas',
       @@ROWCOUNT,
	   used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

-- Situacao coerente com os emprestimos: quem esta aberto fica 'Emprestado', e uma pequena parte do resto esta em 'Manutencao' ou 'Extraviada'
   UPDATE x
      SET x.Situacao = CASE WHEN e.EmprestimoID IS NOT NULL THEN 'Emprestado'
                       WHEN x.ExemplarID % 100 = 0 THEN 'Extraviado'
                       ELSE 'Manutencao'
                        END
     FROM cadastro.Exemplar   x
LEFT JOIN operacao.Emprestimo e ON e.ExemplarID = x.ExemplarID AND e.DataDevolucao IS NULL
    WHERE x.Situacao = 'Disponivel'
      AND (e.EmprestimoID IS NOT NULL OR x.ExemplarID % 100 = 0 OR x.ExemplarID % 50 = 1);

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Situacao dos exemplares',
       @@ROWCOUNT,
	   used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

-- Quanto as reservas de livros, o enunciado nao pede volume, mas nao faria muito sentido a tabela ficar vazia
DECLARE @Hoje      DATE = CAST(GETDATE() AS DATE),
        @QtdLeitor INT = (SELECT COUNT(*) FROM #Leitor),
        @QtdLivro  INT = (SELECT COUNT(*) FROM cadastro.Livro);

INSERT INTO operacao.Reserva (NumeroProtocolo, LeitorID, LivroID, UnidadeID, DataReserva, DataExpiracao, Situacao)
     SELECT NEXT VALUE FOR operacao.SeqProtocolo OVER (ORDER BY r.DataReserva, r.value),
            l.LeitorID,
            lv.LivroID,
            u.UnidadeID,
            r.DataReserva,
            DATEADD(DAY, 7, r.DataReserva),
            CASE WHEN DATEADD(DAY, 7, r.DataReserva) >= @Hoje THEN 'Ativa'
                 ELSE CHOOSE(1 + r.R1 % 4, 'Atendida', 'Atendida', 'Cancelada', 'Expirada')
                  END
       FROM (SELECT g.[value],
                    DATEADD(DAY, -(g.value % 365), @Hoje)                                                   AS DataReserva,
                    CAST(SUBSTRING(HASHBYTES('MD5', CONCAT('reserva', g.value)), 1, 4) AS INT) & 2147483647 AS R1,
                    CAST(SUBSTRING(HASHBYTES('MD5', CONCAT('reserva', g.value)), 5, 4) AS INT) & 2147483647 AS R2,
                    CAST(SUBSTRING(HASHBYTES('MD5', CONCAT('reserva', g.value)), 9, 4) AS INT) & 2147483647 AS R3
               FROM GENERATE_SERIES(1, 20000) g) r
       JOIN #Leitor l ON l.n = 1 + r.R2 % @QtdLeitor
       JOIN (SELECT ROW_NUMBER() OVER (ORDER BY LivroID)   AS n, LivroID FROM cadastro.Livro)     lv ON lv.n = 1 + r.R3 % @QtdLivro
       JOIN (SELECT ROW_NUMBER() OVER (ORDER BY UnidadeID) AS n, UnidadeID FROM cadastro.Unidade) u  ON u.n  = 1 + r.R1 % 5
   ORDER BY r.DataReserva, r.[value];

INSERT INTO #Carga (Etapa, Linhas, LogMB)
SELECT N'Reservas',
       @@ROWCOUNT,
	   used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- 11.3. Resultados, informando tempo e log por etapa
  SELECT Etapa,
         Linhas,
         CAST(DATEDIFF(MILLISECOND, LAG(Momento) OVER (ORDER BY CargaID), Momento) / 1000.0 AS DECIMAL(10,1)) AS Segundos,
         LogMB - LAG(LogMB) OVER (ORDER BY CargaID)                                                           AS LogGeradoMB
    FROM #Carga
ORDER BY CargaID;

SELECT CAST(DATEDIFF(MILLISECOND, MIN(Momento), MAX(Momento)) / 1000.0 AS DECIMAL(10,1)) AS TotalSegundos,
       MAX(LogMB) - MIN(LogMB)                                                           AS TotalLogMB
  FROM #Carga;

-- Tamanho final dos arquivos
SELECT [name],
       [type_desc],
       [size] / 128                                         AS TamanhoMB,
       CAST(FILEPROPERTY([name], 'SpaceUsed') AS INT) / 128 AS UsadoMB
  FROM sys.database_files;

-- Volumes e proporcoes pedidos no enunciado
SELECT (SELECT COUNT(*) FROM cadastro.Unidade)                                                         AS Unidades,
       (SELECT COUNT(*) FROM cadastro.Leitor)                                                          AS Leitores,
       (SELECT COUNT(*) FROM cadastro.Livro)                                                           AS Livros,
       (SELECT COUNT(*) FROM cadastro.Exemplar)                                                        AS Exemplares,
       COUNT(*)                                                                                        AS Emprestimos,
       CAST(100.0 * SUM(CASE WHEN DiasAtraso > 0 THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,2))        AS PercAtrasados,
       CAST(100.0 * SUM(CASE WHEN DataDevolucao IS NULL THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,2)) AS PercAbertos,
       MIN(DataEmprestimo)                                                                             AS Primeiro,
       MAX(DataEmprestimo)                                                                             AS Ultimo
  FROM operacao.Emprestimo;

  SELECT YEAR(DataEmprestimo) AS Ano,
         COUNT(*)             AS Emprestimos
    FROM operacao.Emprestimo
GROUP BY YEAR(DataEmprestimo)
ORDER BY Ano;

-- O mesmo exemplar emprestado duas vezes ao mesmo tempo (o resultado precisa ser zero)
SELECT COUNT(*) AS EmprestimosSobrepostos
  FROM (SELECT DataEmprestimo,
               LAG(ISNULL(DataDevolucao, '9999-12-31')) OVER (PARTITION BY ExemplarID ORDER BY DataEmprestimo, EmprestimoID) AS DevolucaoAnterior
          FROM operacao.Emprestimo) t
 WHERE DevolucaoAnterior > DataEmprestimo;
GO

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  Resultado medido (notebook, SQL Server 2022 Developer Edition). O log quase nao varia entre execucoes, e o tempo varia bastante:                    ##--
--##                                                                                                                                                      ##--
--##  | Indices nonclustered durante a carga | Tempo (INSERT + rebuild) | Log dos emprestimos | Log da secao 11 inteira | Arquivo de log no fim |         ##--
--##  |--------------------------------------|--------------------------|---------------------|-------------------------|-----------------------|         ##--
--##  | Desligados (este script)             | 33 a 63 s                | 545 MB              | 661 MB                  | 1.024 MB              |         ##--
--##  | Ligados (para comparacao)            | 81 s                     | 1.043 MB            | 1.159 MB                | 2.048 MB              |         ##--
--##                                                                                                                                                      ##--
--##  O arquivo de dados continua com 512 MB (222 MB usados) e nao precisou crescer                                                                       ##--
--##                                                                                                                                                      ##--
--##  O log comparado com o esperado:                                                                                                                     ##--
--##  - A tabela de emprestimos tem 79 MB, mas o INSERT dela gerou 461 MB de log, quase 6 vezes mais. Cada linha vira um registro de log com              ##--
--##    cabecalho proprio, e sao dois registros por linha: um para a PK e outro para o UQ_Emprestimo_NumeroProtocolo, que continua ligado                 ##--
--##                                                                                                                                                      ##--
--##  - O REBUILD registra paginas inteiras, nao linhas: os 4 indices geraram so 85 MB. Com eles ligados, seriam quase 500 MB a mais                      ##--
--##                                                                                                                                                      ##--
--##  - Sem BACKUP LOG durante a carga, nada foi liberado: o arquivo de 256 MB cresceu 3x. Log grande em FULL nao quer dizer problema,                    ##--
--##    quer dizer que ninguehm fez backup de log                                                                                                         ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--

-- 11.4. Continuacao do exercicio 06: o custo do DELETE na tabela pai, com e sem indice na FK
BEGIN TRAN;
	INSERT INTO cadastro.Leitor (CPF, Nome) VALUES ('00000000003', N'Teste com indice'), ('00000000004', N'Teste sem indice');

	SET STATISTICS IO, TIME ON;
	DELETE FROM cadastro.Leitor WHERE CPF = '00000000003';
	SET STATISTICS IO, TIME OFF;

	ALTER INDEX IX_Emprestimo_LeitorID ON operacao.Emprestimo DISABLE;

	SET STATISTICS IO, TIME ON;
	DELETE FROM cadastro.Leitor WHERE CPF = '00000000004';
	SET STATISTICS IO, TIME OFF;
ROLLBACK;
GO

--##########################################################################################################################################################--
--##                                                                                                                                                      ##--
--##  Resultado medido, para excluir UM leitor que nao tem nenhum emprestimo:                                                                             ##--
--##                                                                                                                                                      ##--
--##  | indice em Emprestimo.LeitorID | Leituras logicas em Emprestimo | Tempo           |                                                                ##--
--##  |-------------------------------|--------------------------------|-----------------|                                                                ##--
--##  | Com                           | 3                              | 1 a 2 ms        |                                                                ##--
--##  | Sem                           | 10.192 (a tabela inteira)      | cerca de 240 ms |                                                                ##--
--##                                                                                                                                                      ##--
--##########################################################################################################################################################--

-- Com FULL, so o BACKUP LOG libera o espaco usado DENTRO do arquivo de log. O tamanho do arquivo no disco nao muda
-- O CHECKPOINT vem antes porque o log tambem nao eh liberado enquanto houver pagina alterada que ainda nao foi para o arquivo de dados
CHECKPOINT;
BACKUP LOG BibliotecaLab TO DISK = N'C:\SQLBackup\BibliotecaLab\BibliotecaLab_log_apos_carga.trn'
	WITH FORMAT, INIT, CHECKSUM, COMPRESSION, NAME = N'BibliotecaLab - log apos a carga';

SELECT total_log_size_in_bytes / 1048576 AS ArquivoMB,
       used_log_space_in_bytes / 1048576 AS UsadoMB
  FROM sys.dm_db_log_space_usage;

-- Banco carregado e integro
BACKUP DATABASE BibliotecaLab TO DISK = N'C:\SQLBackup\BibliotecaLab\BibliotecaLab_carregado.bak'
	WITH FORMAT, INIT, CHECKSUM, COMPRESSION, NAME = N'BibliotecaLab - full apos a carga';
GO

-- Encerra a trava do inicio da secao 11
SET NOEXEC OFF;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 09 (Alteracoes que custam caro). So depois da secao 11
------------------------------------------------------------------------------------------------------------------------------------------

DROP TABLE IF EXISTS #Medicao;
CREATE TABLE #Medicao
(
	MedicaoID INT IDENTITY(1,1) PRIMARY KEY,
	Operacao  NVARCHAR(100) NOT NULL,
	Momento   DATETIME2(3)  NOT NULL DEFAULT (SYSDATETIME()),
	LogMB     DECIMAL(12,3) NOT NULL
);

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'Inicio',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- 9.1. NOT NULL com DEFAULT
ALTER TABLE operacao.Emprestimo ADD Renovacoes TINYINT NOT NULL CONSTRAINT DF_Emprestimo_Renovacoes DEFAULT (0);

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.1 ADD NOT NULL com DEFAULT',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- 9.2. NULL sem default
ALTER TABLE operacao.Emprestimo ADD Observacao NVARCHAR(200) NULL;

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.2 ADD NULL sem default',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

-- 9.3. INT -> BIGINT na PK
ALTER TABLE operacao.Emprestimo ALTER COLUMN EmprestimoID BIGINT NOT NULL;
GO

SELECT [name]                               AS FK, 
       OBJECT_SCHEMA_NAME(parent_object_id) AS [Schema], 
	   OBJECT_NAME(parent_object_id)        AS TabelaFilha
  FROM sys.foreign_keys
 WHERE referenced_object_id = OBJECT_ID(N'operacao.Emprestimo');

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'(tentativa com erro e consulta)',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

ALTER TABLE operacao.Multa DROP CONSTRAINT FK_Multa_Emprestimo;
ALTER TABLE operacao.Multa DROP CONSTRAINT PK_Multa;

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.3 a) DROP da FK e da PK de Multa',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

ALTER TABLE operacao.Emprestimo DROP CONSTRAINT PK_Emprestimo;

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.3 b) DROP da PK de Emprestimo',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

-- Dois obstaculos que o enunciado nao cita, e que so aparecem depois que a PK sai:
-- Erro 11424: A coluna IDENTITY nao muda de tipo enquanto a tabela tiver coluna calculada PERSISTED. A DiasAtraso precisa sair e voltar
-- Erro 1934: O ALTER COLUMN falha se houver indice filtrado ativo, mesmo com todas as opcoes SET corretas. Basta desligar o indice
ALTER TABLE operacao.Emprestimo DROP COLUMN DiasAtraso;
ALTER INDEX UX_Emprestimo_ExemplarAberto ON operacao.Emprestimo DISABLE;

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.3 c) DROP da DiasAtraso e DISABLE do indice filtrado',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

ALTER TABLE operacao.Emprestimo ALTER COLUMN EmprestimoID BIGINT NOT NULL;

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.3 d) ALTER COLUMN em Emprestimo',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

-- A coluna da FK precisa ter o mesmo tipo da PK
-- Ja auditoria.EmprestimoLog nao tem FK, entao o SQL Server nao avisa que ela ficou para tras
ALTER TABLE operacao.Multa ALTER COLUMN EmprestimoID BIGINT NOT NULL;

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.3 e) ALTER COLUMN em Multa',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

ALTER TABLE operacao.Emprestimo ADD DiasAtraso AS (DATEDIFF(DAY, DataPrevista, DataDevolucao)) PERSISTED;

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.3 f) ADD da DiasAtraso PERSISTED',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

ALTER TABLE operacao.Emprestimo ADD CONSTRAINT PK_Emprestimo PRIMARY KEY CLUSTERED (EmprestimoID);

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.3 g) ADD da PK de Emprestimo',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;

ALTER TABLE operacao.Multa ADD CONSTRAINT PK_Multa PRIMARY KEY CLUSTERED (EmprestimoID);
ALTER TABLE operacao.Multa ADD CONSTRAINT FK_Multa_Emprestimo FOREIGN KEY (EmprestimoID) REFERENCES operacao.Emprestimo (EmprestimoID) ON DELETE CASCADE;

INSERT INTO #Medicao (Operacao, LogMB)
SELECT N'9.3 h) ADD da PK e da FK de Multa',
       used_log_space_in_bytes / 1048576.0
  FROM sys.dm_db_log_space_usage;
GO

WITH Etapa AS
(
	SELECT MedicaoID,
	       Operacao,
	       DATEDIFF(MILLISECOND, LAG(Momento) OVER (ORDER BY MedicaoID), Momento) AS Milissegundos,
	       LogMB - LAG(LogMB) OVER (ORDER BY MedicaoID)                           AS LogGeradoMB
	  FROM #Medicao
)
   SELECT Operacao,
          Milissegundos,
 		  LogGeradoMB
     FROM Etapa
    WHERE Operacao LIKE N'9.%'

UNION ALL

   SELECT N'9.3 TOTAL',
          SUM(Milissegundos),
		  SUM(LogGeradoMB)
    FROM Etapa
   WHERE Operacao LIKE N'9.3%'
ORDER BY Operacao;
GO

--##################################################################################################################################--
--##                                                                                                                              ##--
--##  Resultado medido (2 milhoes de emprestimos, tres execucoes):                                                                ##--
--##                                                                                                                              ##--
--##  | Operacao                              | Tempo      | Log      | O que aconteceu                                        |  ##--
--##  |---------------------------------------|------------|----------|--------------------------------------------------------|  ##--
--##  | 9.1 ADD NOT NULL com DEFAULT          | ate 18 ms  | 0,01 MB  | So metadados                                           |  ##--
--##  | 9.2 ADD NULL sem default              | ate 19 ms  | 0,004 MB | So metadados                                           |  ##--
--##  | 9.3 INT -> BIGINT na PK (total)       | 96 a 141 s | 1.224 MB | Reescreveu a tabela, mais de uma vez                   |  ##--
--##  |     b) DROP da PK                     | 4 a 7 s    | 148 MB   | Vira heap, e os 5 indices nonclustered sao refeitos    |  ##--
--##  |     d) ALTER COLUMN em Emprestimo     | 36 a 53 s  | 427 MB   | Altera linha por linha                                 |  ##--
--##  |     e) ALTER COLUMN em Multa          | 5 a 7 s    | 46 MB    | Altera linha por linha                                 |  ##--
--##  |     f) ADD da DiasAtraso PERSISTED    | 43 a 64 s  | 354 MB   | Calcula e grava linha por linha                        |  ##--
--##  |     g) ADD da PK                      | 6 a 12 s   | 243 MB   | Regrava a tabela ordenada e refaz os 5 indices de novo |  ##--
--##                                                                                                                              ##--
--##  - A 9.1 eh instantânea porque o default constante fica guardado no catalogo, e so vai para a linha quando ela for alterada  ##--
--##    Cuidado: isso vale para Enterprise e Developer. Na edicao Standard, o mesmo comando reescreve a tabela. E um default      ##--
--##    diferente para cada linha, como NEWID(), reescreve em qualquer edicao                                                     ##--
--##                                                                                                                              ##--
--##  - A 9.2 eh instantânea em todas as edicoes: para uma linha antiga, a coluna que nao esta gravada eh NULL                    ##--
--##                                                                                                                              ##--
--##  - Na 9.3, o valor passou de 4 para 8 bytes: todas as linhas mudam de tamanho, e nao ha atalho                               ##--
--##                                                                                                                              ##--
--##  Por que isso importa numa janela de manutencao?                                                                             ##--
--##                                                                                                                              ##--
--##  - O ALTER TABLE segura um bloqueio ate terminar, e ele barra ate rodar um SELECT (NOLOCK).                                  ##--
--##    Em milissegundos, ninguem percebe...mas em dois minutos o sistema para...e em uma tabela 100 vezes maior, seriam horas    ##--
--##                                                                                                                              ##--
--##  - Tudo vai para o log, e de la para o backup de log e para as replicas.                                                     ##--
--##    Se o log encher no meio, o rollback pode demorar mais que a alteracao                                                     ##--
--##                                                                                                                              ##--
--##  - Desligar os indices antes nao ajuda, porque remover e recriar a PK religa todos. Para evitar refaze-los duas vezes,       ##--
--##    eh preciso realizar um DROP INDEX antes                                                                                   ##--
--##                                                                                                                              ##--
--##  - Em producao, o caminho comum eh criar uma tabela nova com BIGINT, copiar em lotes com o sistema no ar e trocar os nomes   ##--
--##                                                                                                                              ##--
--##################################################################################################################################--

-- 9.4. Desfaz tudo com um RESTORE do backup feito depois da carga
USE [master];
GO

ALTER DATABASE BibliotecaLab SET SINGLE_USER WITH ROLLBACK IMMEDIATE;

RESTORE DATABASE BibliotecaLab FROM DISK = N'C:\SQLBackup\BibliotecaLab\BibliotecaLab_carregado.bak' WITH REPLACE, RECOVERY, CHECKSUM, STATS = 25;

ALTER DATABASE BibliotecaLab SET MULTI_USER;
GO

USE BibliotecaLab;
GO

-- Conferencia final
-- Nenhuma FK ou CHECK desconfiada, nenhum indice ou trigger desligado (o resultado precisa vir vazio)
   SELECT 'FK nao confiavel' AS Problema,
          [name]
	 FROM sys.foreign_keys
	WHERE is_not_trusted = 1
	   OR is_disabled = 1

UNION ALL

   SELECT 'CHECK nao confiavel',
          [name]
     FROM sys.check_constraints
	WHERE is_not_trusted = 1
	   OR is_disabled = 1

UNION ALL

   SELECT 'indice desligado',
          [name]
	 FROM sys.indexes
	WHERE is_disabled = 1

UNION ALL

   SELECT 'Trigger desligado',
          [name]
	 FROM sys.triggers
	WHERE is_disabled = 1;
GO

------------------------------------------------------------------------------------------------------------------------------------------
-- 12 (Script de deploy idempotente)
------------------------------------------------------------------------------------------------------------------------------------------

--#####################################################################################################################################################--
--##                                                                                                                                                 ##--
--##  O deploy abaixo eh um lote unico, dentro de uma transacao                                                                                      ##--
--##                                                                                                                                                 ##--
--##  - IF ... IS NULL / IF NOT EXISTS: para o que guarda dados ou eh caro de refazer (tabelas, indices, sequence)                                   ##--
--##  - CREATE OR ALTER: para codigo, que pode ser substituido sem perder nada (trigger, procedure, view, funcao)                                    ##--
--##  - DROP ... IF EXISTS + criacao: para regras que mudam com o tempo, como a lista de situacoes do exemplar                                       ##--
--##                                                                                                                                                 ##--
--##  Limite: IF OBJECT_ID(...) IS NULL so olha se a tabela EXISTE, nao se ela esta igual. Mudanca em tabela ja criada precisa de um bloco proprio,  ##--
--##  como o IF COL_LENGTH(...) IS NULL usado em DiasAtraso                                                                                          ##--
--##                                                                                                                                                 ##--
--##  Testes:                                                                                                                                        ##--
--##                                                                                                                                                 ##--
--##    1 e 2. Banco vazio, duas vezes seguidas: Eh o que acontece ao executar esta secao. A primeira passada cria tudo, a segunda cria 0            ##--
--##        3. Banco ja criado e carregado: troque o USE abaixo por BibliotecaLab e execute so o bloco do deploy. Tambem precisa criar 0             ##--
--##                                                                                                                                                 ##--
--#####################################################################################################################################################--

USE [master];
GO

IF DB_ID(N'BibliotecaLab_Deploy') IS NOT NULL
BEGIN
	ALTER DATABASE BibliotecaLab_Deploy SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
	DROP DATABASE BibliotecaLab_Deploy;
END;
GO

-- Banco descartavel, so para o teste
CREATE DATABASE BibliotecaLab_Deploy;
GO

USE BibliotecaLab_Deploy;
GO

------------------------------------------------------------ INICIO DO DEPLOY ------------------------------------------------------------
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @ObjetosAntes INT = (SELECT COUNT(*) FROM sys.objects WHERE is_ms_shipped = 0),
        @IndicesAntes INT = (SELECT COUNT(*) FROM sys.indexes i JOIN sys.tables t ON t.object_id = i.object_id WHERE i.index_id > 0);

BEGIN TRY
	BEGIN TRAN;

	-- Schemas
	IF SCHEMA_ID(N'cadastro')  IS NULL EXEC (N'CREATE SCHEMA cadastro  AUTHORIZATION dbo');
	IF SCHEMA_ID(N'operacao')  IS NULL EXEC (N'CREATE SCHEMA operacao  AUTHORIZATION dbo');
	IF SCHEMA_ID(N'auditoria') IS NULL EXEC (N'CREATE SCHEMA auditoria AUTHORIZATION dbo');

	-- Sequence (NUNCA recriar, ela voltaria para 1 e repetiria protocolos...)
	IF NOT EXISTS (SELECT 1 FROM sys.sequences WHERE object_id = OBJECT_ID(N'operacao.SeqProtocolo'))
		CREATE SEQUENCE operacao.SeqProtocolo AS INT START WITH 1 INCREMENT BY 1 NO CYCLE CACHE 1000;

	-- Tabelas, pais antes dos filhos
	IF OBJECT_ID(N'cadastro.Unidade', N'U') IS NULL
		CREATE TABLE cadastro.Unidade
		(
			UnidadeID SMALLINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Unidade PRIMARY KEY CLUSTERED,
			Nome      NVARCHAR(100) NOT NULL CONSTRAINT UQ_Unidade_Nome UNIQUE
		);

	IF OBJECT_ID(N'cadastro.Editora', N'U') IS NULL
		CREATE TABLE cadastro.Editora
		(
			EditoraID INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Editora PRIMARY KEY CLUSTERED,
			Nome      NVARCHAR(150) NOT NULL CONSTRAINT UQ_Editora_Nome UNIQUE,
			Cidade    NVARCHAR(100) NOT NULL
		);

	IF OBJECT_ID(N'cadastro.Autor', N'U') IS NULL
		CREATE TABLE cadastro.Autor
		(
			AutorID INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Autor PRIMARY KEY CLUSTERED,
			Nome    NVARCHAR(150) NOT NULL
		);

	IF OBJECT_ID(N'cadastro.Livro', N'U') IS NULL
		CREATE TABLE cadastro.Livro
		(
			LivroID   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Livro PRIMARY KEY CLUSTERED,
			ISBN      CHAR(13) NOT NULL CONSTRAINT UQ_Livro_ISBN UNIQUE
			                            CONSTRAINT CK_Livro_ISBN CHECK (ISBN COLLATE Latin1_General_BIN2 NOT LIKE '%[^0-9]%'),
			Titulo    NVARCHAR(250) NOT NULL,
			EditoraID INT NOT NULL CONSTRAINT FK_Livro_Editora REFERENCES cadastro.Editora (EditoraID)
		);

	IF OBJECT_ID(N'cadastro.LivroAutor', N'U') IS NULL
		CREATE TABLE cadastro.LivroAutor
		(
			LivroID INT NOT NULL CONSTRAINT FK_LivroAutor_Livro REFERENCES cadastro.Livro (LivroID) ON DELETE CASCADE,
			AutorID INT NOT NULL CONSTRAINT FK_LivroAutor_Autor REFERENCES cadastro.Autor (AutorID),
			CONSTRAINT PK_LivroAutor PRIMARY KEY CLUSTERED (LivroID, AutorID)
		);

	IF OBJECT_ID(N'cadastro.Exemplar', N'U') IS NULL
		CREATE TABLE cadastro.Exemplar
		(
			ExemplarID INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Exemplar PRIMARY KEY CLUSTERED,
			LivroID    INT NOT NULL CONSTRAINT FK_Exemplar_Livro REFERENCES cadastro.Livro (LivroID),
			UnidadeID  SMALLINT NOT NULL CONSTRAINT FK_Exemplar_Unidade REFERENCES cadastro.Unidade (UnidadeID),
			Situacao   VARCHAR(12) NOT NULL CONSTRAINT DF_Exemplar_Situacao DEFAULT ('Disponivel')
		);

	IF OBJECT_ID(N'cadastro.Leitor', N'U') IS NULL
		CREATE TABLE cadastro.Leitor
		(
			LeitorID  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Leitor PRIMARY KEY CLUSTERED,
			CPF       CHAR(11) NOT NULL CONSTRAINT UQ_Leitor_CPF UNIQUE
			                            CONSTRAINT CK_Leitor_CPF CHECK (CPF COLLATE Latin1_General_BIN2 NOT LIKE '%[^0-9]%'),
			Nome      NVARCHAR(150) NOT NULL,
			Endereco  NVARCHAR(250) NULL,
			ValidoDe  DATETIME2(3) GENERATED ALWAYS AS ROW START HIDDEN NOT NULL CONSTRAINT DF_Leitor_ValidoDe  DEFAULT ('2020-01-01 00:00:00.000'),
			ValidoAte DATETIME2(3) GENERATED ALWAYS AS ROW END   HIDDEN NOT NULL CONSTRAINT DF_Leitor_ValidoAte DEFAULT ('9999-12-31 23:59:59.999'),
			PERIOD FOR SYSTEM_TIME (ValidoDe, ValidoAte)
		)
		WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = auditoria.LeitorHistorico, DATA_CONSISTENCY_CHECK = ON));

	IF OBJECT_ID(N'cadastro.LeitorTelefone', N'U') IS NULL
		CREATE TABLE cadastro.LeitorTelefone
		(
			LeitorID INT NOT NULL CONSTRAINT FK_LeitorTelefone_Leitor REFERENCES cadastro.Leitor (LeitorID) ON DELETE CASCADE,
			Telefone VARCHAR(11) NOT NULL CONSTRAINT CK_LeitorTelefone_Telefone CHECK (Telefone COLLATE Latin1_General_BIN2 NOT LIKE '%[^0-9]%' AND LEN(Telefone) >= 10),
			CONSTRAINT PK_LeitorTelefone PRIMARY KEY CLUSTERED (LeitorID, Telefone)
		);

	IF OBJECT_ID(N'operacao.Emprestimo', N'U') IS NULL
		CREATE TABLE operacao.Emprestimo
		(
			EmprestimoID    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Emprestimo PRIMARY KEY CLUSTERED,
			NumeroProtocolo INT NOT NULL CONSTRAINT DF_Emprestimo_NumeroProtocolo DEFAULT (NEXT VALUE FOR operacao.SeqProtocolo)
			                             CONSTRAINT UQ_Emprestimo_NumeroProtocolo UNIQUE,
			LeitorID        INT NOT NULL CONSTRAINT FK_Emprestimo_Leitor   REFERENCES cadastro.Leitor (LeitorID),
			ExemplarID      INT NOT NULL CONSTRAINT FK_Emprestimo_Exemplar REFERENCES cadastro.Exemplar (ExemplarID),
			UnidadeID       SMALLINT NOT NULL CONSTRAINT FK_Emprestimo_Unidade  REFERENCES cadastro.Unidade (UnidadeID),
			DataEmprestimo  DATE NOT NULL CONSTRAINT DF_Emprestimo_DataEmprestimo DEFAULT (CAST(GETDATE() AS DATE)),
			DataPrevista    DATE NOT NULL,
			DataDevolucao   DATE NULL,
			CONSTRAINT CK_Emprestimo_DataPrevista  CHECK (DataPrevista  >= DataEmprestimo),
			CONSTRAINT CK_Emprestimo_DataDevolucao CHECK (DataDevolucao >= DataEmprestimo)
		);

	IF OBJECT_ID(N'operacao.Multa', N'U') IS NULL
		CREATE TABLE operacao.Multa
		(
			EmprestimoID  INT NOT NULL CONSTRAINT PK_Multa PRIMARY KEY CLUSTERED
			                           CONSTRAINT FK_Multa_Emprestimo REFERENCES operacao.Emprestimo (EmprestimoID) ON DELETE CASCADE,
			Valor         DECIMAL(10,2) NOT NULL CONSTRAINT CK_Multa_Valor CHECK (Valor >= 0),
			DataPagamento DATE NULL
		);

	IF OBJECT_ID(N'operacao.Reserva', N'U') IS NULL
		CREATE TABLE operacao.Reserva
		(
			ReservaID       INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Reserva PRIMARY KEY CLUSTERED,
			NumeroProtocolo INT NOT NULL CONSTRAINT DF_Reserva_NumeroProtocolo DEFAULT (NEXT VALUE FOR operacao.SeqProtocolo)
			                             CONSTRAINT UQ_Reserva_NumeroProtocolo UNIQUE,
			LeitorID        INT NOT NULL CONSTRAINT FK_Reserva_Leitor REFERENCES cadastro.Leitor (LeitorID),
			LivroID         INT NOT NULL CONSTRAINT FK_Reserva_Livro REFERENCES cadastro.Livro (LivroID),
			UnidadeID       SMALLINT NOT NULL CONSTRAINT FK_Reserva_Unidade REFERENCES cadastro.Unidade (UnidadeID),
			DataReserva     DATE NOT NULL CONSTRAINT DF_Reserva_DataReserva DEFAULT (CAST(GETDATE() AS DATE)),
			DataExpiracao   DATE NOT NULL,
			Situacao        VARCHAR(10) NOT NULL CONSTRAINT DF_Reserva_Situacao DEFAULT ('Ativa'),
			CONSTRAINT CK_Reserva_DataExpiracao CHECK (DataExpiracao >= DataReserva)
		);

	IF OBJECT_ID(N'auditoria.EmprestimoLog', N'U') IS NULL
		CREATE TABLE auditoria.EmprestimoLog
		(
			EmprestimoLogID BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_EmprestimoLog PRIMARY KEY CLUSTERED,
			EmprestimoID    INT NOT NULL,
			NumeroProtocolo INT NOT NULL,
			DataHora        DATETIME2(3) NOT NULL CONSTRAINT DF_EmprestimoLog_DataHora DEFAULT (SYSDATETIME()),
			Usuario         SYSNAME NOT NULL CONSTRAINT DF_EmprestimoLog_Usuario  DEFAULT (ORIGINAL_LOGIN())
		);

	-- Evolucao de uma tabela que ja existia, que eh a coluna DiasAtraso do exercicio 8
	IF COL_LENGTH(N'operacao.Emprestimo', N'DiasAtraso') IS NULL
		ALTER TABLE operacao.Emprestimo ADD DiasAtraso AS (DATEDIFF(DAY, DataPrevista, DataDevolucao)) PERSISTED;

	-- Listas de valores sempre recriadas
	-- Para incluir uma situacao, nova bastar editar a lista
	ALTER TABLE cadastro.Exemplar DROP CONSTRAINT IF EXISTS CK_Exemplar_Situacao;
	ALTER TABLE cadastro.Exemplar WITH CHECK ADD CONSTRAINT CK_Exemplar_Situacao CHECK (Situacao IN ('Disponivel', 'Emprestado', 'Reservado', 'Manutencao', 'Extraviado'));

	ALTER TABLE operacao.Reserva DROP CONSTRAINT IF EXISTS CK_Reserva_Situacao;
	ALTER TABLE operacao.Reserva WITH CHECK ADD CONSTRAINT CK_Reserva_Situacao CHECK (Situacao IN ('Ativa', 'Atendida', 'Cancelada', 'Expirada'));

	-- Indices
	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'operacao.Emprestimo') AND [name] = N'UX_Emprestimo_ExemplarAberto')
		CREATE UNIQUE INDEX UX_Emprestimo_ExemplarAberto ON operacao.Emprestimo (ExemplarID) WHERE DataDevolucao IS NULL;

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'cadastro.Livro') AND [name] = N'IX_Livro_EditoraID')
		CREATE INDEX IX_Livro_EditoraID ON cadastro.Livro (EditoraID);

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'cadastro.LivroAutor') AND [name] = N'IX_LivroAutor_AutorID')
		CREATE INDEX IX_LivroAutor_AutorID ON cadastro.LivroAutor (AutorID);

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'cadastro.Exemplar') AND [name] = N'IX_Exemplar_LivroID')
		CREATE INDEX IX_Exemplar_LivroID ON cadastro.Exemplar (LivroID);

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'cadastro.Exemplar') AND [name] = N'IX_Exemplar_UnidadeID')
		CREATE INDEX IX_Exemplar_UnidadeID ON cadastro.Exemplar (UnidadeID);

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'operacao.Emprestimo') AND [name] = N'IX_Emprestimo_LeitorID')
		CREATE INDEX IX_Emprestimo_LeitorID ON operacao.Emprestimo (LeitorID);

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'operacao.Emprestimo') AND [name] = N'IX_Emprestimo_ExemplarID')
		CREATE INDEX IX_Emprestimo_ExemplarID ON operacao.Emprestimo (ExemplarID);

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'operacao.Emprestimo') AND [name] = N'IX_Emprestimo_UnidadeID')
		CREATE INDEX IX_Emprestimo_UnidadeID ON operacao.Emprestimo (UnidadeID);

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'operacao.Reserva') AND [name] = N'IX_Reserva_LeitorID')
		CREATE INDEX IX_Reserva_LeitorID ON operacao.Reserva (LeitorID);

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'operacao.Reserva') AND [name] = N'IX_Reserva_LivroID')
		CREATE INDEX IX_Reserva_LivroID ON operacao.Reserva (LivroID);

	IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'operacao.Reserva') AND [name] = N'IX_Reserva_UnidadeID')
		CREATE INDEX IX_Reserva_UnidadeID ON operacao.Reserva (UnidadeID);

	-- Trigger. O CREATE TRIGGER precisa ser o primeiro comando do lote, por isso o EXEC
	EXEC (N' CREATE OR ALTER TRIGGER operacao.trg_Emprestimo_Auditoria ON operacao.Emprestimo
			 AFTER INSERT
			 AS
			 BEGIN
				 SET NOCOUNT ON;
			
				 INSERT INTO auditoria.EmprestimoLog (EmprestimoID, NumeroProtocolo)
				 SELECT EmprestimoID, 
				        NumeroProtocolo
				   FROM inserted;
			        END;');
	COMMIT;

	SELECT DB_NAME()                                                                                                                AS Banco,
	       (SELECT COUNT(*) FROM sys.objects WHERE is_ms_shipped = 0) - @ObjetosAntes                                               AS ObjetosCriados,
	       (SELECT COUNT(*) FROM sys.indexes i JOIN sys.tables t ON t.object_id = i.object_id WHERE i.index_id > 0) - @IndicesAntes AS IndicesCriados;
END TRY
BEGIN CATCH
	IF @@TRANCOUNT > 0 ROLLBACK;
	THROW;
END CATCH;
GO
-------------------------------------------------------------- FIM DO DEPLOY --------------------------------------------------------------

SET XACT_ABORT OFF;
GO

-- O banco criado pelo deploy eh igual ao que foi construido passo a passo nas secoes 03 a 08? (o resultado precisa vir vazio)
WITH Laboratorio AS
(
	SELECT CONCAT(s.[name], N'.', t.[name], N'.', c.[name]) COLLATE DATABASE_DEFAULT                                                        AS Objeto,
	       CONCAT(TYPE_NAME(c.user_type_id), N'(', c.max_length, N',', c.[precision], N',', c.scale, N') null=', c.is_nullable,
	              N' identity=', c.is_identity, N' calculada=', cc.[definition], N' persistida=', cc.is_persisted) COLLATE DATABASE_DEFAULT AS Definicao
	  FROM BibliotecaLab.sys.tables           t
	  JOIN BibliotecaLab.sys.schemas          s  ON s.[schema_id] = t.[schema_id]
	  JOIN BibliotecaLab.sys.columns          c  ON c.object_id = t.object_id
 LEFT JOIN BibliotecaLab.sys.computed_columns cc ON cc.object_id = c.object_id AND cc.column_id = c.column_id
 
 UNION ALL

	SELECT [name],
	       [definition]
	  FROM BibliotecaLab.sys.check_constraints

	UNION ALL

	SELECT [name],
	       [definition]
	  FROM BibliotecaLab.sys.default_constraints

	UNION ALL

	SELECT [name],
	       delete_referential_action_desc
	  FROM BibliotecaLab.sys.foreign_keys

	UNION ALL

	SELECT i.[name], 
	       CONCAT(i.[type_desc], N' unique=', i.is_unique, N' filtro=', i.filter_definition, N' colunas=',
	             (SELECT STRING_AGG(c.[name], N',') WITHIN GROUP (ORDER BY ic.key_ordinal)
	                FROM BibliotecaLab.sys.index_columns ic
	                JOIN BibliotecaLab.sys.columns       c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
	               WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id))
	  FROM BibliotecaLab.sys.indexes i
	  JOIN BibliotecaLab.sys.tables  t ON t.object_id = i.object_id
),
Deploy AS
(
	SELECT CONCAT(s.[name], N'.', t.[name], N'.', c.[name]) COLLATE DATABASE_DEFAULT                                                        AS Objeto,
	       CONCAT(TYPE_NAME(c.user_type_id), N'(', c.max_length, N',', c.[precision], N',', c.scale, N') null=', c.is_nullable,
	              N' identity=', c.is_identity, N' calculada=', cc.[definition], N' persistida=', cc.is_persisted) COLLATE DATABASE_DEFAULT AS Definicao
	  FROM BibliotecaLab_Deploy.sys.tables           t
	  JOIN BibliotecaLab_Deploy.sys.schemas          s  ON s.[schema_id] = t.[schema_id]
	  JOIN BibliotecaLab_Deploy.sys.columns          c  ON c.object_id = t.object_id
 LEFT JOIN BibliotecaLab_Deploy.sys.computed_columns cc ON cc.object_id = c.object_id AND cc.column_id = c.column_id

 UNION ALL
	
	SELECT [name],
	       [definition]
	  FROM BibliotecaLab_Deploy.sys.check_constraints
	
	UNION ALL
	
	SELECT [name],
	       [definition]
	  FROM BibliotecaLab_Deploy.sys.default_constraints
	
	UNION ALL
	
	SELECT [name],
	       delete_referential_action_desc
	  FROM BibliotecaLab_Deploy.sys.foreign_keys
	
	UNION ALL
	
	SELECT i.[name],
	       CONCAT(i.[type_desc], N' unique=', i.is_unique, N' filtro=', i.filter_definition, N' colunas=',
	             (SELECT STRING_AGG(c.[name], N',') WITHIN GROUP (ORDER BY ic.key_ordinal)
	                FROM BibliotecaLab_Deploy.sys.index_columns ic
	                JOIN BibliotecaLab_Deploy.sys.columns       c  ON c.object_id = ic.object_id AND c.column_id = ic.column_id
	               WHERE ic.object_id = i.object_id
				     AND ic.index_id = i.index_id))
	  FROM BibliotecaLab_Deploy.sys.indexes i
	  JOIN BibliotecaLab_Deploy.sys.tables  t ON t.object_id = i.object_id
)
SELECT 'So no laboratorio' AS Origem, 
       *
  FROM (SELECT * 
          FROM Laboratorio
		
		EXCEPT
		
		SELECT *
		  FROM Deploy) a

UNION ALL

SELECT 'So no deploy',
       *
  FROM (SELECT *
          FROM Deploy
		
		EXCEPT
		
		SELECT *
		  FROM Laboratorio) b;
GO

-- O banco de teste ja cumpriu o papel dele
USE [master];
GO

DROP DATABASE IF EXISTS BibliotecaLab_Deploy;
GO

-- Desliga a trava da secao 02, caso ela tenha sido acionada
SET NOEXEC OFF;
GO
