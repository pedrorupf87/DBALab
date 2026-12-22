# Inventário da instância ESTUDO

Ficha levantada em **22/12/2026** com o script [cenario-01.sql](../Respostas/cenario-01.sql). Para atualizar, rode o script de novo e revise as tabelas abaixo.

> O nome do servidor e o login de domínio foram omitidos de propósito, porque este repositório é público.

## Versão

| Item | Valor |
|---|---|
| Instância | `ESTUDO` (nomeada, serviço `MSSQL$ESTUDO`) |
| Produto | SQL Server 2022 Developer Edition (64-bit) |
| Build | **16.0.1230.4** (RTM + GDR, KB5136059, de 08/12/2026) |
| CU instalada | Nenhuma |
| CU mais recente | CU28 (KB5125472), build 16.0.4325.4, de 12/11/2026 |
| Atraso | **28 CUs** |
| Collation do servidor | `Latin1_General_CI_AS` |

A instância não tem nenhuma CU, mas está em dia com as correções de segurança, porque recebe os pacotes GDR. Pelos ERRORLOGs, ela passou do build 16.0.1220.3 para o 16.0.1230.4 na madrugada de 16/12/2026, provavelmente pelo Windows Update.

A versão foi confirmada pelo `sqlcmd`, que devolveu o mesmo build.

## Servidor

| Item | Valor |
|---|---|
| Núcleos | 4 físicos, 8 lógicos, 1 nó NUMA |
| Memória física | 32.506 MB |
| Memória visível ao SQL Server | cerca de 4.400 a 5.000 MB (varia com a memória livre do Windows) |
| Memória em uso pelo SQL Server | cerca de 300 MB |
| Dados e log | `C:\Program Files\Microsoft SQL Server\MSSQL16.ESTUDO\MSSQL\DATA\` |
| Backup | `C:\Program Files\Microsoft SQL Server\MSSQL16.ESTUDO\MSSQL\Backup` |
| ERRORLOG | `C:\Program Files\Microsoft SQL Server\MSSQL16.ESTUDO\MSSQL\Log\ERRORLOG` (atual + 6 anteriores) |
| TCP/IP | **Desabilitado**: só há conexão local, por memória compartilhada |
| Porta do DAC | 50367, apenas em `127.0.0.1` e `::1` |
| Autenticação | Mista (Windows e SQL Server) |

## Serviços

| Serviço | Conta | Início | Situação |
|---|---|---|---|
| `MSSQL$ESTUDO` | `NT Service\MSSQL$ESTUDO` | Automático | Em execução |
| `SQLAgent$ESTUDO` | `NT Service\SQLAgent$ESTUDO` | Automático | Em execução |
| `SQLBrowser` | `NT AUTHORITY\LOCALSERVICE` | Automático | Em execução |
| `SQLWriter` | `LocalSystem` | Automático | Em execução |
| `MSSQL$SQLEXPRESS` | `NT Service\MSSQL$SQLEXPRESS` | Automático | Em execução |

*Instant File Initialization*: **desabilitado**.

A `SQLEXPRESS` é outra instância na mesma máquina e não faz parte deste inventário.

## Configurações diferentes do padrão

| Opção | Padrão | Atual | Observação |
|---|---|---|---|
| `Agent XPs` | 0 | 1 | Ligada automaticamente quando o Agent inicia |
| `default full-text language` | 1033 | 1046 | Português (Brasil) |
| `default language` | 0 | 27 | Português (Brasil) |
| `max degree of parallelism` | 0 | 8 | Igual ao número de núcleos lógicos |
| `max server memory (MB)` | 2147483647 | 8192 | Limite de 8 GB |
| `show advanced options` | 0 | 1 | Só exibe as opções avançadas |

Não há nenhuma alteração pendente de `RECONFIGURE` ou de restart.

## Bancos

| Banco | Dados (MB) | Log (MB) | Recovery | Compat. | Owner | Collation | Page verify | Último full |
|---|---|---|---|---|---|---|---|---|
| `master` | 6,56 | 2,25 | SIMPLE | 160 | `sa` | `Latin1_General_CI_AS` | CHECKSUM | Nunca |
| `tempdb` | 64,00 | 8,00 | SIMPLE | 160 | `sa` | `Latin1_General_CI_AS` | CHECKSUM | Não se aplica |
| `model` | 8,00 | 8,00 | FULL | 160 | `sa` | `Latin1_General_CI_AS` | CHECKSUM | Nunca |
| `msdb` | 18,56 | 23,81 | SIMPLE | 160 | `sa` | `Latin1_General_CI_AS` | CHECKSUM | Nunca |
| `Northwind` | 8,00 | 72,00 | FULL | 160 | login de domínio | `Latin1_General_CI_AS` | CHECKSUM | Nunca |
| `AdventureWorks2022` | 200,00 | 72,00 | SIMPLE | 160 | login de domínio | `SQL_Latin1_General_CP1_CI_AS` | CHECKSUM | Nunca |

- O `msdb` tem um backup full do `AdventureWorks2022` de 23/05/2023, mas ele foi feito em outro servidor e veio junto com o restore. Não conta como backup desta instância.
- "Nunca" significa que não há registro no `msdb`. O tamanho do `tempdb` é o inicial.

## Observações do ERRORLOG

Última inicialização: 21/12/2026, das 08:02:39 às 08:03:40, sem erros e com todos os bancos recuperados.

| Mensagem | O que significa | Ação |
|---|---|---|
| `Using conventional memory in the memory manager` | A conta de serviço não tem o privilégio *Lock pages in memory*, então o Windows pode mandar a memória do SQL Server para o disco | Avaliar no cenário 04 |
| `A significant part of sql server process memory has been paged out` | O Windows fez exatamente isso. Foram **202 avisos** entre 21/12 08:59 e 22/12 10:07 | Avaliar no cenário 04 |
| `Database Instant File Initialization: desabilitado` | Ao criar ou crescer um arquivo de dados, o SQL Server preenche tudo com zeros, o que é mais lento | Avaliar no cenário 04 |
| `Server is listening on [ 127.0.0.1 <ipv4> 50367]` | Parece a porta da instância, mas é a do DAC, como mostra a linha seguinte do log | Nenhuma |
| `could not register the Service Principal Name (SPN)` | Sem SPN não há Kerberos, e a autenticação do Windows usa NTLM | Nenhuma no laboratório |
| `A self-generated certificate was successfully loaded for encryption` | Não há certificado próprio instalado. Clientes mais novos exigem `-C` ou *Trust server certificate* | Nenhuma no laboratório |
| `Starting up database 'mssqlsystemresource'` | Banco oculto e somente leitura onde ficam os objetos de sistema | Nenhuma |
| `Starting up database 'model_msdb'` e `'model_replicatedmaster'` | Modelos internos do SQL Server 2022 para os *contained availability groups* | Nenhuma |
| `Parallel redo is started / shutdown` | Fase de *redo* do recovery de cada banco, feita com várias threads | Nenhuma |
| `SQL Trace ID 1 was started by login "sa"` | É o *default trace*, que já vem ligado | Nenhuma |
| `Buffer pool extension is already disabled` | Recurso que estende o cache para um SSD. Não está em uso | Nenhuma |
| `Detected pause instruction latency` / `Spin divider value used` | Ajuste interno dos spinlocks conforme o processador | Nenhuma |

## Pontos de atenção

| # | Situação | Risco | Onde tratar |
|---|---|---|---|
| 1 | Nenhum banco tem backup full | Perda total em caso de falha. O `Northwind` está em FULL, mas, sem um full, o log se comporta como no SIMPLE | Antes do cenário 02 e na Fase03 |
| 2 | 28 CUs de atraso | Bugs já corrigidos continuam presentes | Cenário 02 |
| 3 | Dados, log e backup no disco `C:` | A falha de um único disco leva os bancos e os backups juntos | Fase03 |
| 4 | `Northwind` e `AdventureWorks2022` com owner pessoal | O owner deixa de ser resolvido se o login for removido | `ALTER AUTHORIZATION ON DATABASE::<banco> TO sa` |
| 5 | Memória paginada e sem *Lock pages in memory* | Lentidão ao voltar a usar a instância | Cenário 04 |
| 6 | `SQLEXPRESS` na mesma máquina | Disputa memória com a `ESTUDO` e, depois, com a `INST02` | Cenário 04 |
| 7 | Collation do `AdventureWorks2022` diferente da do servidor | Erro 468 ao comparar texto com tabelas temporárias | Usar `COLLATE DATABASE_DEFAULT` |
| 8 | Login `sa` habilitado, com autenticação mista | Alvo conhecido para tentativas de senha | Fase04 |
