# LM | Gestão Clínica Inteligente — versão em rede

Aplicativo da clínica com **login individual**, **banco de dados compartilhado** e **permissões por perfil**
(Administrador, Profissional de saúde, Recepção, Financeiro).

- **GitHub Pages** publica o site (as telas). Não guarda dados de pacientes.
- **Supabase** guarda os dados, as fotos, os logins e o histórico de quem alterou o quê.

> Faça tudo logado nas contas **da titular da clínica**. Senhas: quem digita e guarda é ela (ou você, ao lado dela). Não envie senhas por mensagem.

Tempo estimado: 30 a 40 minutos. Os nomes dos menus podem variar um pouco conforme atualizações do Supabase e do GitHub.

---

## Parte 1 — Supabase (banco de dados)

### 1. Criar o projeto
1. Em **supabase.com/dashboard**, clique em **New project**.
2. **Name:** `lm-clinica` (ou outro).
3. **Database Password:** clique em **Generate a password**, **copie e guarde** em local seguro (gerenciador de senhas). Ela não é usada no dia a dia, mas é necessária para manutenção.
4. **Region:** **South America (São Paulo)**.
5. **Plano:** o gratuito serve para começar e testar. Para pacientes reais, o **Pro** é recomendado (backups diários e sem pausa por inatividade). No gratuito, o projeto pausa após 1 semana sem uso e não há backup automático.
6. Clique em **Create new project** e aguarde 1–2 minutos.

### 2. Criar o banco do aplicativo
1. No menu lateral, abra **SQL Editor** → **New query**.
2. Abra o arquivo `supabase/0001_lm_banco_clinica.sql` (deste pacote) em um editor de texto, **copie tudo** e cole no SQL Editor.
3. Clique em **Run**. Deve aparecer **Success. No rows returned**.
   - Se aparecer aviso sobre "operação destrutiva", pode confirmar: o script só cria as estruturas do aplicativo.

### 3. Fechar o cadastro público
1. **Authentication** → **Sign In / Providers** (ou **Settings**).
2. Desative **Allow new users to sign up**.
   Assim, só entra quem for convidado.
3. Em **Email**, mantenha **Confirm email** ativado.

### 4. Copiar o endereço e a chave pública
1. Clique em **Connect** (topo do projeto) ou abra **Project Settings → API Keys**.
2. Copie:
   - **Project URL** — algo como `https://abcdefgh.supabase.co`
   - **Publishable key** — começa com `sb_publishable_` (em projetos antigos: chave **anon public**)
3. **Não copie** a *secret key* nem a *service_role*.

---

## Parte 2 — GitHub (site)

### 5. Criar o repositório
1. Em **github.com**, clique em **+** → **New repository**.
2. **Repository name:** `lm-clinica`.
3. Marque **Public** (o GitHub Pages gratuito exige repositório público; o código não contém dados nem senhas — os dados ficam só no Supabase, protegidos pelo login).
4. Clique em **Create repository**.

### 6. Enviar os arquivos
1. Na página do repositório, clique em **uploading an existing file** (ou **Add file → Upload files**).
2. **Arraste o conteúdo da pasta** `lm-clinica-site` deste pacote (não a pasta em si): `index.html`, `config.js`, `.nojekyll`, `README.md` e as pastas `assets` e `supabase`.
   - Se o `.nojekyll` não aparecer por ser arquivo oculto, tudo bem: o site funciona sem ele.
3. Clique em **Commit changes**.
4. Confira se a pasta **assets** apareceu com as 3 imagens do mapa facial.

### 7. Colocar o endereço e a chave no config.js
1. No repositório, abra `config.js` → ícone de **lápis** (Edit).
2. Troque `https://COLE-AQUI-O-ENDERECO.supabase.co` pelo **Project URL** e `COLE_AQUI_A_CHAVE_PUBLICA` pela **Publishable key** (mantenha as aspas).
3. **Commit changes**.

### 8. Publicar o site
1. **Settings** do repositório → **Pages**.
2. **Source:** *Deploy from a branch* · **Branch:** `main` · pasta **/ (root)** → **Save**.
3. Aguarde 1–3 minutos e recarregue a página: aparece o endereço, por exemplo `https://NOME-DO-USUARIO.github.io/lm-clinica/`. **Copie esse endereço.**

---

## Parte 3 — Ligar o site ao banco e primeiro acesso

### 9. Informar o endereço do site ao Supabase
1. Supabase → **Authentication → URL Configuration**.
2. **Site URL:** cole o endereço do site (ex.: `https://NOME-DO-USUARIO.github.io/lm-clinica/`).
3. **Redirect URLs → Add URL:** o mesmo endereço seguido de `**` (ex.: `https://NOME-DO-USUARIO.github.io/lm-clinica/**`).
4. **Save**.

### 10. Criar o acesso da administradora (titular)
1. Supabase → **Authentication → Users → Add user → Send invitation**.
2. Informe o **e-mail da titular** e envie.
3. Ela abre o e-mail **"You have been invited"**, clica no link e cria a senha no próprio aplicativo (mínimo 10 caracteres, letras e números).
4. Na tela **Configurar a clínica**, informa o nome da clínica e o próprio nome → **Criar clínica**. Ela passa a ser **Administradora**.

> O e-mail padrão do Supabase tem limite de poucos envios por hora. Se o convite não chegar, aguarde e veja a caixa de spam.

### 11. Trazer os dados do aplicativo antigo (no Claude)
1. No aplicativo antigo: **Dados e sincronização → Backup e recuperação → Baixar backup completo** (arquivo .zip).
2. No site novo: **Dados e sincronização → Backup e recuperação → Importar backup**.
   (Ou, para começar do zero: **Começar com base vazia**, no card "Primeiros passos".)
3. Na aba **Sincronização**, siga o assistente: **Gerar cópia de segurança** → marque a aprovação → **Enviar ao banco da clínica**.
4. O indicador no topo deve mostrar **Sincronizado**.

### 12. Incluir colaboradores
1. Supabase → **Authentication → Users → Add user → Send invitation** com o e-mail do colaborador.
2. Ele(a) abre o convite, cria a senha e entra (verá "Acesso pendente").
3. No aplicativo, a administradora abre **Equipe e acessos**, informa o e-mail, o nome e o **perfil**, e clica em **Incluir**.
4. O colaborador clica em **Verificar novamente** e já entra com o perfil definido.

---

## Perfis de acesso (padrão)

| Área | Administrador | Profissional | Recepção | Financeiro |
|---|---|---|---|---|
| Pacientes (cadastro) | vê e grava | vê e grava | vê e grava | vê |
| Agenda | vê e grava | vê e grava | vê e grava | vê |
| Prontuário, anamnese, atendimentos, mapa facial, alergias | vê e grava | vê e grava | — | — |
| Fotos e arquivos clínicos | vê e grava | vê e grava | — | — |
| Procedimentos e preços | vê e grava | vê e grava | vê | vê e grava |
| Orçamentos | vê e grava | vê e grava | vê e grava | vê e grava |
| Estoque | vê e grava | vê e grava | — | vê e grava |
| Financeiro | vê e grava | vê e grava | — | vê e grava |
| Configurações da clínica | vê e grava | vê | vê | vê |

As permissões são conferidas **pelo servidor** em toda leitura e gravação (não só escondidas na tela). Podem ser ajustadas na tabela `lm_perms` do Supabase.

## Segurança e cuidados

- **Duas pessoas alterando o mesmo registro**: o banco recusa a segunda gravação e o aplicativo mostra o conflito para escolha — nada é sobrescrito em silêncio.
- **Auditoria**: cada criação, alteração e exclusão fica registrada pelo servidor (quem, quando, versão anterior). A administradora vê em **Equipe e acessos → Auditoria do servidor** e pode restaurar versões anteriores.
- **Exclusões** feitas no aplicativo são recuperáveis pela auditoria.
- **Sair**: ao clicar em **Sair**, os dados guardados naquele aparelho são apagados (continuam no banco). Use sempre em computador compartilhado.
- **Desativar um colaborador** em **Equipe e acessos** corta o acesso aos dados na próxima consulta do aparelho dele e apaga a cópia local.
- **Backups**: no plano gratuito não há backup automático — baixe o **backup completo** periodicamente (Dados e sincronização). No Pro, há backups diários.
- **LGPD**: usar um banco externo não garante sozinho a conformidade. Verifique o contrato de tratamento de dados (DPA) do Supabase, mantenha uma política de privacidade e termos de consentimento, use senhas fortes e desative acessos de quem sair da equipe.
- **Nunca** publique a chave secreta (`sb_secret_…`/`service_role`). Se isso acontecer, o próprio site mostra um alerta e não funciona; gere uma nova chave no Supabase.

## Estrutura

```
index.html          aplicativo (React, arquivo único)
config.js           endereço e chave pública do Supabase
assets/             imagens do mapa facial
supabase/0001_lm_banco_clinica.sql   banco, permissões, auditoria e armazenamento de arquivos
```
