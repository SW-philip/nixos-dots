# Kid's books and comics, read in KOReader (home/kid/apps.nix). prepko adds to it
# from any machine, no rebuild: scp book.epub surface:/var/lib/kid-books/
{ ... }:
{
  environment.persistence."/persist".directories = [
    { directory = "/var/lib/kid-books"; user = "prepko"; group = "users"; mode = "0755"; }
  ];
}
