-- Troca a base das URLs de arquivo gravadas nos registros, depois que os objetos forem
-- copiados para o storage novo mantendo o MESMO caminho (bucket/caminho).
-- Uso: psql "$DESTINO_URL" -v antiga='https://<projeto>.supabase.co/storage/v1/object/public' \
--                          -v nova='https://arquivos.evoluacrm.com.br' -f 05-reescrever-urls-storage.sql
-- Colunas encontradas com URL de storage (medido em 17/11/2026):
--   profiles.avatar_url (5), client_feira_photos.photo_url (3), email_signatures.signature_html (7),
--   proposals.blocks (2), proposals.variables (2), proposal_templates.blocks (2),
--   email_invitation_log.body (299 — histórico de e-mails enviados; opcional).
-- task_attachments.file_path e opportunity_attachments.file_path guardam só o caminho: não mudam.
BEGIN;
SET LOCAL session_replication_role = replica;  -- não disparar versionamento/auditoria
UPDATE public.profiles            SET avatar_url     = replace(avatar_url, :'antiga', :'nova')     WHERE avatar_url     LIKE :'antiga' || '%';
UPDATE public.client_feira_photos SET photo_url      = replace(photo_url, :'antiga', :'nova')      WHERE photo_url      LIKE :'antiga' || '%';
UPDATE public.email_signatures    SET signature_html = replace(signature_html, :'antiga', :'nova') WHERE strpos(signature_html, :'antiga') > 0;
UPDATE public.proposals           SET blocks    = replace(blocks::text, :'antiga', :'nova')::jsonb,
                                      variables = replace(variables::text, :'antiga', :'nova')::jsonb
                                  WHERE strpos(blocks::text, :'antiga') > 0 OR strpos(variables::text, :'antiga') > 0;
UPDATE public.proposal_templates  SET blocks    = replace(blocks::text, :'antiga', :'nova')::jsonb WHERE strpos(blocks::text, :'antiga') > 0;
UPDATE public.email_invitation_log SET body     = replace(body, :'antiga', :'nova')                WHERE strpos(body, :'antiga') > 0;
COMMIT;
