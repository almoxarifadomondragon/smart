# Correção da sessão na conferência de destinatários — 02/12/2026

Causa: app.js importava api.js?v=3.1.20261202, enquanto administration.js importava api.js sem a query. São URLs de módulo distintas, portanto o segundo módulo não recebia setSession do login e enviava a chamada preview_recipients sem Authorization. O Supabase corretamente negava a execução anônima.

Inspeção de leitura no projeto oficial qrcpprvxjgcnlxyushsg confirmou ambas as assinaturas de preview_recipients e finalize_picking com EXECUTE para authenticated, sem concessão a anon. Nenhuma alteração de ACL, função SQL ou dado foi necessária.

Alterações: public/administration.js usa exatamente a mesma URL de API do login; public/app.js versiona a dependência administration.js; public/index.html carrega a entrada 3.1.20261202.1 para renovar o cache.

Testes: test/recipient-session.test.mjs executa reviewRecipients com os módulos reais e transporte simulado, verifica Authorization, aprovação da conferência e identidade única de todas as importações de API. Suíte completa: 136 aprovados, zero falhas, zero ignorados. Nenhum romaneio foi confirmado ou e-mail enviado durante esta correção.
